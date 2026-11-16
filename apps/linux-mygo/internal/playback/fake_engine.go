package playback

import (
	"sync"
	"time"
)

// FakeEngine is an in-memory player for tests (no audio device / network).
type FakeEngine struct {
	mu         sync.Mutex
	url        string
	playing    bool
	positionMs int
	durationMs int
	startedAt  time.Time
	basePos    int
	onEnd      func()
	loadCount  int
	warmURL    string
	lastLoad   string
	rate       float64
}

// NewFakeEngine returns a 60s fake media source.
func NewFakeEngine() *FakeEngine {
	return &FakeEngine{durationMs: 60_000, rate: 1}
}

func (e *FakeEngine) Load(url string) error {
	e.mu.Lock()
	defer e.mu.Unlock()
	e.url = url
	e.lastLoad = url
	e.loadCount++
	e.playing = false
	e.positionMs = 0
	e.basePos = 0
	if e.warmURL == url {
		e.warmURL = ""
	}
	return nil
}

func (e *FakeEngine) Play() error {
	e.mu.Lock()
	defer e.mu.Unlock()
	if e.playing {
		return nil
	}
	e.playing = true
	e.startedAt = time.Now()
	e.basePos = e.positionMs
	return nil
}

func (e *FakeEngine) Pause() error {
	e.mu.Lock()
	defer e.mu.Unlock()
	if !e.playing {
		return nil
	}
	e.positionMs = e.liveLocked()
	e.playing = false
	return nil
}

func (e *FakeEngine) SeekMs(positionMs int) error {
	e.mu.Lock()
	defer e.mu.Unlock()
	if positionMs < 0 {
		positionMs = 0
	}
	if positionMs > e.durationMs {
		positionMs = e.durationMs
	}
	e.positionMs = positionMs
	e.basePos = positionMs
	if e.playing {
		e.startedAt = time.Now()
	}
	return nil
}

func (e *FakeEngine) PositionMs() int {
	e.mu.Lock()
	defer e.mu.Unlock()
	return e.liveLocked()
}

func (e *FakeEngine) DurationMs() int {
	e.mu.Lock()
	defer e.mu.Unlock()
	return e.durationMs
}

func (e *FakeEngine) Playing() bool {
	e.mu.Lock()
	defer e.mu.Unlock()
	return e.playing
}

func (e *FakeEngine) Close() error {
	e.mu.Lock()
	defer e.mu.Unlock()
	e.playing = false
	e.url = ""
	return nil
}

func (e *FakeEngine) SetOnEnd(fn func()) {
	e.mu.Lock()
	e.onEnd = fn
	e.mu.Unlock()
}

func (e *FakeEngine) Buffering() bool { return false }

func (e *FakeEngine) Warm(url string) {
	e.mu.Lock()
	e.warmURL = url
	e.mu.Unlock()
}

func (e *FakeEngine) DropWarm() {
	e.mu.Lock()
	e.warmURL = ""
	e.mu.Unlock()
}

func (e *FakeEngine) SetRate(rate float64) {
	e.mu.Lock()
	defer e.mu.Unlock()
	if rate <= 0 {
		rate = 1
	}
	e.rate = rate
}

// Rate returns the last SetRate value (tests).
func (e *FakeEngine) Rate() float64 {
	e.mu.Lock()
	defer e.mu.Unlock()
	return e.rate
}

// FireEnd invokes the OnEnd callback (tests).
func (e *FakeEngine) FireEnd() {
	e.mu.Lock()
	fn := e.onEnd
	e.playing = false
	e.positionMs = e.durationMs
	e.mu.Unlock()
	if fn != nil {
		fn()
	}
}

// LoadCount returns how many times Load was called.
func (e *FakeEngine) LoadCount() int {
	e.mu.Lock()
	defer e.mu.Unlock()
	return e.loadCount
}

// WarmURL returns the URL last passed to Warm.
func (e *FakeEngine) WarmURL() string {
	e.mu.Lock()
	defer e.mu.Unlock()
	return e.warmURL
}

func (e *FakeEngine) liveLocked() int {
	if !e.playing {
		return e.positionMs
	}
	elapsed := int(time.Since(e.startedAt) / time.Millisecond)
	pos := e.basePos + elapsed
	if pos >= e.durationMs {
		e.playing = false
		e.positionMs = e.durationMs
		return e.durationMs
	}
	return pos
}

var _ Engine = (*FakeEngine)(nil)
