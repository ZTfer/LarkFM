package playback

import (
	"sync"
	"time"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/core"
)

// Controller is the global player: load/play/pause/seek + progress + queue/sleep.
type Controller struct {
	mu sync.Mutex

	engine  Engine
	states  core.EpisodeStateRepository
	queue   core.QueueRepository
	history core.ListeningHistoryRepository

	current         *core.EpisodePlaybackIdentity
	status          core.PlaybackStatus
	lastError       string
	lastPersisted   *time.Time
	continuousPlay  bool
	sleep           *core.SleepTimer
	handlingEnd     bool
	onChange        func()
}

// NewController wires an engine and progress store.
func NewController(engine Engine, states core.EpisodeStateRepository) *Controller {
	return &Controller{
		engine:         engine,
		states:         states,
		status:         core.PlaybackIdle,
		continuousPlay: true,
		sleep:          core.NewSleepTimer(),
	}
}

// AttachQueueHistory enables continuous play and history writes.
func (c *Controller) AttachQueueHistory(queue core.QueueRepository, history core.ListeningHistoryRepository) {
	c.mu.Lock()
	c.queue = queue
	c.history = history
	c.mu.Unlock()
}

// SetContinuousPlay updates the continuous-play preference.
func (c *Controller) SetContinuousPlay(enabled bool) {
	c.mu.Lock()
	c.continuousPlay = enabled
	c.mu.Unlock()
	c.notify()
}

// ContinuousPlay reports the preference.
func (c *Controller) ContinuousPlay() bool {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.continuousPlay
}

// SleepTimer returns the mutable sleep timer.
func (c *Controller) SleepTimer() *core.SleepTimer {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.sleep
}

// SetSleepMode configures the sleep timer.
func (c *Controller) SetSleepMode(mode core.SleepTimerMode) {
	c.mu.Lock()
	c.sleep.SetMode(mode, time.Now())
	c.mu.Unlock()
	c.notify()
}

// SetOnChange registers a UI invalidate callback.
func (c *Controller) SetOnChange(fn func()) {
	c.mu.Lock()
	c.onChange = fn
	c.mu.Unlock()
}

// Status returns the current playback status.
func (c *Controller) Status() core.PlaybackStatus {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.status
}

// Current returns the loaded episode identity, if any.
func (c *Controller) Current() *core.EpisodePlaybackIdentity {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.current == nil {
		return nil
	}
	cp := *c.current
	return &cp
}

// LastError returns the last load/play failure message.
func (c *Controller) LastError() string {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.lastError
}

// PositionMs returns the engine position.
func (c *Controller) PositionMs() int {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.engine == nil {
		return 0
	}
	return c.engine.PositionMs()
}

// DurationMs returns the engine duration (0 if unknown).
func (c *Controller) DurationMs() int {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.engine == nil {
		return 0
	}
	return c.engine.DurationMs()
}

// Play loads (if needed) and starts the episode. Resumes saved progress when available.
func (c *Controller) Play(ep core.EpisodePlaybackIdentity) error {
	c.mu.Lock()
	c.status = core.PlaybackLoading
	c.lastError = ""
	c.sleep.ClearFiredFlag()
	c.mu.Unlock()
	c.notify()

	if err := c.engine.Load(ep.PlaybackURL()); err != nil {
		c.fail(err)
		return err
	}

	startMs := 0
	if c.states != nil {
		if st, err := c.states.FetchState(ep.FeedKey, ep.EpisodeKey); err == nil && st != nil && !st.IsCompleted {
			startMs = st.PositionMs
		}
	}
	if startMs > 0 {
		_ = c.engine.SeekMs(startMs)
	}
	if err := c.engine.Play(); err != nil {
		c.fail(err)
		return err
	}

	c.mu.Lock()
	cp := ep
	c.current = &cp
	c.status = core.PlaybackPlaying
	c.mu.Unlock()
	_ = c.persistNow(false)
	_ = c.recordHistory(ep)
	c.notify()
	return nil
}

// Pause stops playback and immediately persists position.
func (c *Controller) Pause() error {
	c.mu.Lock()
	if c.current == nil {
		c.mu.Unlock()
		return nil
	}
	c.mu.Unlock()

	if err := c.engine.Pause(); err != nil {
		c.fail(err)
		return err
	}
	c.mu.Lock()
	c.status = core.PlaybackPaused
	c.mu.Unlock()
	if err := c.persistNow(true); err != nil {
		return err
	}
	c.notify()
	return nil
}

// SeekMs seeks; persists immediately when not playing.
func (c *Controller) SeekMs(positionMs int) error {
	if err := c.engine.SeekMs(positionMs); err != nil {
		return err
	}
	c.mu.Lock()
	paused := c.status == core.PlaybackPaused || c.status == core.PlaybackIdle
	c.mu.Unlock()
	if paused {
		_ = c.persistNow(true)
	}
	c.notify()
	return nil
}

// Tick persists progress while playing, polls sleep minutes, and detects natural end.
func (c *Controller) Tick() {
	c.mu.Lock()
	status := c.status
	sleep := c.sleep
	c.mu.Unlock()
	if status != core.PlaybackPlaying {
		return
	}

	now := time.Now()
	if sleep != nil && sleep.PollMinutes(now) {
		_ = c.Pause()
		return
	}

	dur := c.engine.DurationMs()
	pos := c.engine.PositionMs()
	if dur > 0 && pos >= dur {
		c.HandleEnded()
		return
	}

	c.mu.Lock()
	last := c.lastPersisted
	c.mu.Unlock()
	if core.ShouldThrottlePersist(now, last) {
		_ = c.persistNow(false)
	}
}

// HandleEnded marks completion and optionally continues into the queue.
func (c *Controller) HandleEnded() {
	c.mu.Lock()
	if c.handlingEnd || c.current == nil {
		c.mu.Unlock()
		return
	}
	c.handlingEnd = true
	cur := *c.current
	sleep := c.sleep
	continuous := c.continuousPlay
	queue := c.queue
	states := c.states
	c.mu.Unlock()
	defer func() {
		c.mu.Lock()
		c.handlingEnd = false
		c.mu.Unlock()
	}()

	_ = c.engine.Pause()
	if states != nil {
		_ = states.MarkCompleted(cur.FeedKey, cur.EpisodeKey)
	}
	_ = c.recordHistory(cur)

	if sleep != nil && (sleep.HandleEpisodeEnded() || sleep.FiredBlockingNext) {
		c.mu.Lock()
		c.status = core.PlaybackPaused
		c.mu.Unlock()
		c.notify()
		return
	}

	if continuous && queue != nil {
		next, err := queue.DequeueFront()
		if err == nil && next != nil {
			if identity, ok := next.PlaybackIdentity(); ok {
				_ = c.Play(identity)
				return
			}
		}
	}

	c.mu.Lock()
	c.status = core.PlaybackEnded
	c.mu.Unlock()
	c.notify()
}

// RestoreMostRecent loads the latest episode state as paused without autoplay.
func (c *Controller) RestoreMostRecent() (*core.EpisodeStateSnapshot, error) {
	if c.states == nil {
		return nil, nil
	}
	st, err := c.states.FetchMostRecentlyPlayed()
	if err != nil || st == nil {
		return st, err
	}

	enc := ""
	if st.EnclosureURL != nil {
		enc = *st.EnclosureURL
	}
	ep := core.EpisodePlaybackIdentity{
		FeedKey:      st.FeedKey,
		EpisodeKey:   st.EpisodeKey,
		Title:        st.Title,
		EnclosureURL: enc,
		DurationMs:   st.DurationMs,
	}

	if enc != "" {
		if err := c.engine.Load(ep.PlaybackURL()); err != nil {
			c.mu.Lock()
			c.current = &ep
			c.status = core.PlaybackPaused
			c.lastError = err.Error()
			c.mu.Unlock()
			c.notify()
			return st, nil
		}
		_ = c.engine.SeekMs(st.PositionMs)
		_ = c.engine.Pause()
	}

	c.mu.Lock()
	c.current = &ep
	c.status = core.PlaybackPaused
	c.lastError = ""
	c.mu.Unlock()
	c.notify()
	return st, nil
}

// Close releases the engine.
func (c *Controller) Close() error {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.engine == nil {
		return nil
	}
	return c.engine.Close()
}

func (c *Controller) recordHistory(ep core.EpisodePlaybackIdentity) error {
	c.mu.Lock()
	history := c.history
	c.mu.Unlock()
	if history == nil {
		return nil
	}
	enc := ep.EnclosureURL
	return history.UpsertHistory(core.ListeningHistorySnapshot{
		FeedKey:        ep.FeedKey,
		EpisodeKey:     ep.EpisodeKey,
		Title:          ep.Title,
		EnclosureURL:   &enc,
		DurationMs:     ep.DurationMs,
		LastListenedAt: time.Now().UTC(),
	})
}

func (c *Controller) persistNow(force bool) error {
	c.mu.Lock()
	cur := c.current
	states := c.states
	last := c.lastPersisted
	c.mu.Unlock()
	if cur == nil || states == nil {
		return nil
	}
	now := time.Now()
	if !force && !core.ShouldThrottlePersist(now, last) {
		return nil
	}
	pos := c.engine.PositionMs()
	dur := c.engine.DurationMs()
	var durPtr *int
	if dur > 0 {
		durPtr = &dur
	} else if cur.DurationMs != nil {
		durPtr = cur.DurationMs
	}
	enc := cur.EnclosureURL
	snap := core.EpisodeStateSnapshot{
		FeedKey:      cur.FeedKey,
		EpisodeKey:   cur.EpisodeKey,
		PositionMs:   pos,
		DurationMs:   durPtr,
		IsCompleted:  false,
		LastPlayedAt: now.UTC(),
		Title:        cur.Title,
		EnclosureURL: &enc,
	}
	if err := states.UpsertProgress(snap); err != nil {
		return err
	}
	c.mu.Lock()
	c.lastPersisted = &now
	c.mu.Unlock()
	return nil
}

func (c *Controller) fail(err error) {
	c.mu.Lock()
	c.status = core.PlaybackFailed
	c.lastError = err.Error()
	c.mu.Unlock()
	c.notify()
}

func (c *Controller) notify() {
	c.mu.Lock()
	fn := c.onChange
	c.mu.Unlock()
	if fn != nil {
		fn()
	}
}
