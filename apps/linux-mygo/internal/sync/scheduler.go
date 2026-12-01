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
	mu        sync.Mutex
	lifecycle sync.Mutex
	stopped   bool
	engine    *Engine
	stop      chan struct{}
	ticker    *time.Ticker
	debounce  *time.Timer
	onDone    func(core.SyncResult)
	inflight  sync.WaitGroup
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
	s.lifecycle.Lock()
	defer s.lifecycle.Unlock()
	s.mu.Lock()
	s.stopPeriodicLocked()
	stop := make(chan struct{})
	ticker := time.NewTicker(PeriodicInterval)
	s.stopped = false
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
				s.runOnce(stop)
			}
		}
	}()
}

// StopPeriodic stops the timer/debounce and waits for in-flight syncs.
func (s *Scheduler) StopPeriodic() {
	s.lifecycle.Lock()
	defer s.lifecycle.Unlock()
	s.mu.Lock()
	s.stopped = true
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
	return s.runOnce(nil)
}

// RequestSync debounces playback-driven sync by 10 seconds.
func (s *Scheduler) RequestSync() {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.stopped {
		return
	}
	if s.debounce != nil && s.debounce.Stop() {
		s.inflight.Done()
	}
	s.inflight.Add(1)
	var timer *time.Timer
	timer = time.AfterFunc(DebounceInterval, func() {
		defer s.inflight.Done()
		s.mu.Lock()
		current := !s.stopped && s.debounce == timer
		if current {
			s.debounce = nil
		}
		s.mu.Unlock()
		if current {
			s.runOnceBody()
		}
	})
	s.debounce = timer
}

func (s *Scheduler) runOnce(period <-chan struct{}) core.SyncResult {
	s.mu.Lock()
	if s.stopped || (period != nil && s.stop != period) {
		s.mu.Unlock()
		return core.SyncResult{Status: core.SyncSkipped, Error: "sync stopped"}
	}
	s.inflight.Add(1)
	s.mu.Unlock()
	defer s.inflight.Done()
	return s.runOnceBody()
}

func (s *Scheduler) runOnceBody() core.SyncResult {
	if s.engine == nil {
		return core.SyncResult{Status: core.SyncFailed, Error: "nil engine"}
	}
	result := s.engine.Sync()
	if result.Status == core.SyncSkipped && result.Error == "" {
		return result
	}
	s.mu.Lock()
	fn := s.onDone
	s.mu.Unlock()
	if fn != nil {
		fn(result)
	}
	return result
}
