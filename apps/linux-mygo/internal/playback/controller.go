package playback

import (
	"sync"
	"time"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/core"
)

// Controller is the global player: load/play/pause/seek + progress persistence.
type Controller struct {
	mu sync.Mutex

	engine Engine
	states core.EpisodeStateRepository

	current       *core.EpisodePlaybackIdentity
	status        core.PlaybackStatus
	lastError     string
	lastPersisted *time.Time
	onChange      func()
}

// NewController wires an engine and progress store.
func NewController(engine Engine, states core.EpisodeStateRepository) *Controller {
	return &Controller{
		engine: engine,
		states: states,
		status: core.PlaybackIdle,
	}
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

// Tick persists progress while playing, throttled to 5s.
func (c *Controller) Tick() {
	c.mu.Lock()
	status := c.status
	last := c.lastPersisted
	c.mu.Unlock()
	if status != core.PlaybackPlaying {
		return
	}
	now := time.Now()
	if !core.ShouldThrottlePersist(now, last) {
		return
	}
	_ = c.persistNow(false)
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
