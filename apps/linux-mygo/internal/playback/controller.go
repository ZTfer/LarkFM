package playback

import (
	"context"
	"sync"
	"time"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/core"
)

// PreviousRestartMs: MediaPrevious seeks to 0 only when past this position.
const PreviousRestartMs = 3000

// Controller is the global player: load/play/pause/seek + progress + queue/sleep.
type Controller struct {
	mu     sync.Mutex
	loadMu sync.Mutex

	engine          Engine
	states          core.EpisodeStateRepository
	queue           core.QueueRepository
	history         core.ListeningHistoryRepository
	removeQueueItem func(core.FeedKey, core.EpisodeKey) error

	current        *core.EpisodePlaybackIdentity
	status         core.PlaybackStatus
	lastError      string
	lastPersisted  *time.Time
	continuousPlay bool
	rate           float64
	skipBackSec    int
	skipForwardSec int
	sleep          *core.SleepTimer
	handlingEnd    bool
	gen            int
	closed         bool
	cancelLoad     context.CancelFunc
	onChange       func()
}

// NewController wires an engine and progress store.
func NewController(engine Engine, states core.EpisodeStateRepository) *Controller {
	c := &Controller{
		engine:         engine,
		states:         states,
		status:         core.PlaybackIdle,
		continuousPlay: true,
		rate:           1,
		skipBackSec:    15,
		skipForwardSec: 30,
		sleep:          core.NewSleepTimer(),
	}
	if engine != nil {
		engine.SetOnEnd(func() { c.HandleEnded() })
	}
	return c
}

// AttachQueueHistory enables continuous play and history writes.
func (c *Controller) AttachQueueHistory(queue core.QueueRepository, history core.ListeningHistoryRepository) {
	c.mu.Lock()
	c.queue = queue
	c.history = history
	c.mu.Unlock()
}

func (c *Controller) SetQueueRemoval(remove func(core.FeedKey, core.EpisodeKey) error) {
	c.mu.Lock()
	c.removeQueueItem = remove
	c.mu.Unlock()
}

// SetContinuousPlay updates the continuous-play preference.
func (c *Controller) SetContinuousPlay(enabled bool) {
	c.mu.Lock()
	c.continuousPlay = enabled
	c.mu.Unlock()
	c.notify()
}

// ApplyPrefs updates rate and skip lengths from persisted preferences.
func (c *Controller) ApplyPrefs(p core.Prefs) {
	c.mu.Lock()
	c.continuousPlay = p.ContinuousPlay
	c.rate = core.NormalizePlaybackRate(p.PlaybackRate)
	c.skipBackSec = core.NormalizeSkipSeconds(p.SkipBackSec, 15)
	c.skipForwardSec = core.NormalizeSkipSeconds(p.SkipForwardSec, 30)
	rate := c.rate
	engine := c.engine
	c.mu.Unlock()
	if engine != nil {
		engine.SetRate(rate)
	}
	c.notify()
}

// Rate returns the current playback rate.
func (c *Controller) Rate() float64 {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.rate
}

// SetRate updates playback speed and applies it to the engine.
func (c *Controller) SetRate(rate float64) {
	rate = core.NormalizePlaybackRate(rate)
	c.mu.Lock()
	c.rate = rate
	engine := c.engine
	c.mu.Unlock()
	if engine != nil {
		engine.SetRate(rate)
	}
	c.notify()
}

// SkipBackSec returns configured rewind seconds.
func (c *Controller) SkipBackSec() int {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.skipBackSec
}

// SkipForwardSec returns configured forward-skip seconds.
func (c *Controller) SkipForwardSec() int {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.skipForwardSec
}

// SetSkipSeconds updates skip lengths.
func (c *Controller) SetSkipSeconds(back, forward int) {
	c.mu.Lock()
	c.skipBackSec = core.NormalizeSkipSeconds(back, 15)
	c.skipForwardSec = core.NormalizeSkipSeconds(forward, 30)
	c.mu.Unlock()
	c.notify()
}

// SkipBack seeks backward by the configured step.
func (c *Controller) SkipBack() error {
	c.mu.Lock()
	sec := c.skipBackSec
	c.mu.Unlock()
	pos := c.PositionMs() - sec*1000
	if pos < 0 {
		pos = 0
	}
	return c.SeekMs(pos)
}

// SkipForward seeks forward by the configured step.
func (c *Controller) SkipForward() error {
	c.mu.Lock()
	sec := c.skipForwardSec
	dur := 0
	c.mu.Unlock()
	if c.engine != nil {
		dur = c.DurationMs()
	}
	pos := c.PositionMs() + sec*1000
	if dur > 0 && pos > dur {
		pos = dur
	}
	return c.SeekMs(pos)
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

// Buffering reports whether the engine is waiting on network bytes.
func (c *Controller) Buffering() bool {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.engine == nil {
		return false
	}
	return c.engine.Buffering()
}

// Play starts loading the episode asynchronously. Returns nil once loading is
// scheduled; check Status / LastError for the outcome.
func (c *Controller) Play(ep core.EpisodePlaybackIdentity) error {
	c.mu.Lock()
	if c.closed {
		c.mu.Unlock()
		return nil
	}
	c.cancelPendingLoad()
	loadContext, cancel := context.WithCancel(context.Background())
	c.cancelLoad = cancel
	c.status = core.PlaybackLoading
	c.lastError = ""
	c.sleep.ClearFiredFlag()
	cp := ep
	c.current = &cp
	c.gen++
	gen := c.gen
	engine := c.engine
	states := c.states
	c.mu.Unlock()
	c.notify()

	go func() {
		c.loadMu.Lock()
		defer c.loadMu.Unlock()
		c.mu.Lock()
		current := gen == c.gen
		c.mu.Unlock()
		if !current {
			return
		}
		load := func(_ context.Context, url string) error { return engine.Load(url) }
		if cancellable, ok := engine.(interface {
			load(context.Context, string) error
		}); ok {
			load = cancellable.load
		}
		if err := load(loadContext, ep.PlaybackURL()); err != nil {
			c.finishLoad(gen, ep, err, false)
			return
		}
		startMs := 0
		if states != nil {
			if st, err := states.FetchState(ep.FeedKey, ep.EpisodeKey); err == nil && st != nil && !st.IsCompleted {
				startMs = st.PositionMs
			}
		}
		c.mu.Lock()
		if gen != c.gen {
			c.mu.Unlock()
			return
		}
		if startMs > 0 {
			_ = engine.SeekMs(startMs)
		}
		engine.SetRate(c.rate)
		err := engine.Play()
		c.mu.Unlock()
		if err != nil {
			c.finishLoad(gen, ep, err, false)
			return
		}
		c.finishLoad(gen, ep, nil, true)
	}()
	return nil
}

func (c *Controller) finishLoad(gen int, ep core.EpisodePlaybackIdentity, err error, playing bool) {
	c.mu.Lock()
	if gen != c.gen {
		c.mu.Unlock()
		return
	}
	if err != nil {
		c.cancelPendingLoad()
		c.status = core.PlaybackFailed
		c.lastError = err.Error()
		c.mu.Unlock()
		c.notify()
		return
	}
	// The loaded stream belongs to the engine until replacement or Close.
	c.cancelLoad = nil
	cp := ep
	c.current = &cp
	if playing {
		c.status = core.PlaybackPlaying
	} else {
		c.status = core.PlaybackPaused
	}
	c.lastError = ""
	_ = c.persistCurrentLocked(false)
	_ = c.recordHistoryLocked(ep)
	c.mu.Unlock()
	c.maybeWarmNext()
	c.notify()
}

// Pause stops playback and immediately persists position.
func (c *Controller) Pause() error {
	c.mu.Lock()
	if c.current == nil {
		c.mu.Unlock()
		return nil
	}
	engine := c.engine
	loading := c.status == core.PlaybackLoading
	c.gen++
	c.cancelPendingLoad()
	err := engine.Pause()
	if err == nil {
		c.status = core.PlaybackPaused
		if !loading {
			err = c.persistCurrentLocked(true)
		}
	} else {
		c.status = core.PlaybackFailed
		c.lastError = err.Error()
	}
	c.mu.Unlock()
	c.notify()
	return err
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

// SeekToStartIfPast restarts the current episode when far enough in (Previous).
func (c *Controller) SeekToStartIfPast() bool {
	if c.PositionMs() <= PreviousRestartMs {
		return false
	}
	_ = c.SeekMs(0)
	return true
}

// Tick persists progress while playing and polls sleep minutes.
// Natural end is handled by Engine OnEnd → HandleEnded.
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
	removeQueueItem := c.removeQueueItem
	states := c.states
	engine := c.engine
	c.mu.Unlock()
	defer func() {
		c.mu.Lock()
		c.handlingEnd = false
		c.mu.Unlock()
	}()

	_ = engine.Pause()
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
		if removeQueueItem == nil {
			removeQueueItem = queue.Remove
		}
		next, err := queue.PeekFront()
		if err == nil && next != nil {
			if identity, ok := next.PlaybackIdentity(); ok {
				if err := removeQueueItem(next.FeedKey, next.EpisodeKey); err == nil {
					_ = c.Play(identity)
					return
				}
			}
		}
	}

	if engine != nil {
		engine.DropWarm()
	}
	c.mu.Lock()
	c.status = core.PlaybackEnded
	c.mu.Unlock()
	c.notify()
}

func (c *Controller) maybeWarmNext() {
	c.mu.Lock()
	continuous := c.continuousPlay
	queue := c.queue
	engine := c.engine
	c.mu.Unlock()
	if !continuous || queue == nil || engine == nil {
		return
	}
	next, err := queue.PeekFront()
	if err != nil || next == nil {
		engine.DropWarm()
		return
	}
	id, ok := next.PlaybackIdentity()
	if !ok {
		return
	}
	engine.Warm(id.PlaybackURL())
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
	c.gen++ // invalidate in-flight loads
	c.closed = true
	c.cancelPendingLoad()
	engine := c.engine
	c.mu.Unlock()
	if engine == nil {
		return nil
	}
	engine.DropWarm()
	return engine.Close()
}

// StopFeed invalidates playback before a podcast and its files are removed.
func (c *Controller) StopFeed(feedKey core.FeedKey) error {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.current == nil || c.current.FeedKey != feedKey {
		return nil
	}
	c.gen++
	c.cancelPendingLoad()
	c.current = nil
	c.status = core.PlaybackIdle
	c.lastError = ""
	c.lastPersisted = nil
	return c.engine.Close()
}

func (c *Controller) cancelPendingLoad() {
	if c.cancelLoad != nil {
		c.cancelLoad()
		c.cancelLoad = nil
	}
}

func (c *Controller) recordHistory(ep core.EpisodePlaybackIdentity) error {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.recordHistoryLocked(ep)
}

func (c *Controller) recordHistoryLocked(ep core.EpisodePlaybackIdentity) error {
	if c.history == nil {
		return nil
	}
	enc := ep.EnclosureURL
	return c.history.UpsertHistory(core.ListeningHistorySnapshot{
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
	defer c.mu.Unlock()
	return c.persistCurrentLocked(force)
}

func (c *Controller) persistCurrentLocked(force bool) error {
	cur := c.current
	states := c.states
	last := c.lastPersisted
	engine := c.engine
	if cur == nil || states == nil || engine == nil || c.status == core.PlaybackLoading {
		return nil
	}
	now := time.Now()
	if !force && !core.ShouldThrottlePersist(now, last) {
		return nil
	}
	pos := engine.PositionMs()
	dur := engine.DurationMs()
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
	c.lastPersisted = &now
	return nil
}

func (c *Controller) notify() {
	c.mu.Lock()
	fn := c.onChange
	c.mu.Unlock()
	if fn != nil {
		fn()
	}
}
