package sync

import (
	"sync"
	"time"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/core"
)

const PeriodicInterval = 5 * time.Minute

// DebounceInterval is the playback-driven sync debounce. Tests may shorten it.
var DebounceInterval = 10 * time.Second

// Scheduler triggers sync on login, period, and debounced playback.
type Scheduler struct {
	mu       sync.Mutex
	engine   *Engine
	stop     chan struct{}
	ticker   *time.Ticker
	debounce *time.Timer
	onDone   func(core.SyncResult)
}

// NewScheduler wraps an engine.
func NewScheduler(engine *Engine) *Scheduler {
	return &Scheduler{engine: engine}
}

// SetOnDone registers a completion callback.
func (s *Scheduler) SetOnDone(fn func(core.SyncResult)) {
	s.mu.Lock()
	s.onDone = fn
	s.mu.Unlock()
}

// StartPeriodic begins the 5-minute timer and runs an immediate sync.
func (s *Scheduler) StartPeriodic() {
	s.mu.Lock()
	s.stopPeriodicLocked()
	stop := make(chan struct{})
	s.stop = stop
	s.ticker = time.NewTicker(PeriodicInterval)
	s.mu.Unlock()

	go s.runOnce()
	go func() {
		for {
			select {
			case <-stop:
				return
			case <-s.ticker.C:
				s.runOnce()
			}
		}
	}()
}

// StopPeriodic stops the timer and debounce.
func (s *Scheduler) StopPeriodic() {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.stopPeriodicLocked()
}

func (s *Scheduler) stopPeriodicLocked() {
	if s.stop != nil {
		close(s.stop)
		s.stop = nil
	}
	if s.ticker != nil {
		s.ticker.Stop()
		s.ticker = nil
	}
	if s.debounce != nil {
		s.debounce.Stop()
		s.debounce = nil
	}
}

// SyncNow runs immediately (no-op if already syncing inside engine).
func (s *Scheduler) SyncNow() core.SyncResult {
	return s.runOnce()
}

// RequestSync debounces playback-driven sync by 10 seconds.
func (s *Scheduler) RequestSync() {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.debounce != nil {
		s.debounce.Stop()
	}
	s.debounce = time.AfterFunc(DebounceInterval, func() {
		s.runOnce()
	})
}

func (s *Scheduler) runOnce() core.SyncResult {
	if s.engine == nil {
		return core.SyncResult{Status: core.SyncFailed, Error: "nil engine"}
	}
	result := s.engine.Sync()
	s.mu.Lock()
	fn := s.onDone
	s.mu.Unlock()
	if fn != nil {
		fn(result)
	}
	return result
}
