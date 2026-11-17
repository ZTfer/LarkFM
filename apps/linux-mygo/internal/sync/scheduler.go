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
	inflight sync.WaitGroup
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
	ticker := time.NewTicker(PeriodicInterval)
	s.stop = stop
	s.ticker = ticker
	s.inflight.Add(1)
	s.mu.Unlock()

	go func() {
		defer s.inflight.Done()
		s.runOnceBody()
	}()
	go func() {
		for {
			select {
			case <-stop:
				return
			case <-ticker.C:
				s.runOnce()
			}
		}
	}()
}

// StopPeriodic stops the timer/debounce and waits for in-flight syncs.
func (s *Scheduler) StopPeriodic() {
	s.mu.Lock()
	s.stopPeriodicLocked()
	s.mu.Unlock()
	s.inflight.Wait()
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
		if s.debounce.Stop() {
			// Timer was still pending; balance the Add from RequestSync.
			s.inflight.Done()
		}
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
		if s.debounce.Stop() {
			s.inflight.Done()
		}
		s.debounce = nil
	}
	s.inflight.Add(1)
	s.debounce = time.AfterFunc(DebounceInterval, func() {
		defer s.inflight.Done()
		s.mu.Lock()
		s.debounce = nil
		s.mu.Unlock()
		s.runOnceBody()
	})
}

func (s *Scheduler) runOnce() core.SyncResult {
	s.inflight.Add(1)
	defer s.inflight.Done()
	return s.runOnceBody()
}

func (s *Scheduler) runOnceBody() core.SyncResult {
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
