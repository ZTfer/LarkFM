// Package app owns process-scoped services that outlive any single window
// or page. Persistence is opened here and exposed through core interfaces.
package app

import (
	"fmt"
	"sync"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/core"
	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/persistence"
	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/platform"
)

// Stage is the delivery stage currently wired into the binary.
const Stage = "L1"

// Phase is the bootstrap state of long-lived services.
type Phase string

const (
	PhaseIdle        Phase = "idle"
	PhaseLoading     Phase = "loading"
	PhaseReady       Phase = "ready"
	PhaseUnavailable Phase = "unavailable"
)

// StoreOpener opens a library database at path. Tests inject failures here.
type StoreOpener func(path string) (*persistence.Store, error)

// Services is the long-lived application facade.
type Services struct {
	mu sync.Mutex

	stage    string
	phase    Phase
	lastErr  string
	path     string
	open     StoreOpener
	store    *persistence.Store
	subs     core.SubscriptionRepository
	redraw   func()
	subCount int
}

// Option configures Services construction.
type Option func(*Services)

// WithStorePath overrides the on-disk library path.
func WithStorePath(path string) Option {
	return func(s *Services) { s.path = path }
}

// WithStoreOpener replaces the default persistence.Open.
func WithStoreOpener(open StoreOpener) Option {
	return func(s *Services) { s.open = open }
}

// NewServices builds the default process services for a desktop session.
func NewServices(opts ...Option) *Services {
	s := &Services{
		stage: Stage,
		phase: PhaseIdle,
		open:  persistence.Open,
	}
	for _, opt := range opts {
		opt(s)
	}
	if s.path == "" {
		path, err := platform.LibraryDBPath()
		if err != nil {
			// Path resolution failure surfaces on Bootstrap.
			s.path = ""
			s.lastErr = err.Error()
		} else {
			s.path = path
		}
	}
	return s
}

// SetRedraw registers a UI invalidate callback (typically window.Invalidate).
func (s *Services) SetRedraw(fn func()) {
	s.mu.Lock()
	s.redraw = fn
	s.mu.Unlock()
}

// StageLabel returns the human-readable delivery stage shown in the shell.
func (s *Services) StageLabel() string {
	if s == nil || s.stage == "" {
		return Stage
	}
	return s.stage
}

// Phase returns the current bootstrap phase.
func (s *Services) Phase() Phase {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.phase
}

// LastError returns the last open failure message (empty when ready).
func (s *Services) LastError() string {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.lastErr
}

// SubscriptionCount is a cheap ready-state probe for the shell.
func (s *Services) SubscriptionCount() int {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.subCount
}

// Subscriptions returns the repository when ready; otherwise nil.
func (s *Services) Subscriptions() core.SubscriptionRepository {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.subs
}

// LibraryPath returns the configured SQLite path.
func (s *Services) LibraryPath() string {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.path
}

// Bootstrap opens the library. Failures set PhaseUnavailable and do not
// delete the database file. Safe to call again for retry.
func (s *Services) Bootstrap() {
	s.mu.Lock()
	s.phase = PhaseLoading
	s.lastErr = ""
	if s.store != nil {
		_ = s.store.Close()
		s.store = nil
		s.subs = nil
		s.subCount = 0
	}
	path := s.path
	open := s.open
	s.mu.Unlock()
	s.notify()

	if path == "" {
		s.fail(fmt.Errorf("library path unavailable"))
		return
	}
	if open == nil {
		s.fail(fmt.Errorf("store opener missing"))
		return
	}

	store, err := open(path)
	if err != nil {
		s.fail(err)
		return
	}

	repo := store.Subscriptions()
	list, err := repo.ListSubscriptions(true)
	if err != nil {
		_ = store.Close()
		s.fail(err)
		return
	}

	s.mu.Lock()
	s.store = store
	s.subs = repo
	s.subCount = len(list)
	s.phase = PhaseReady
	s.lastErr = ""
	s.mu.Unlock()
	s.notify()
}

// Retry is an alias of Bootstrap for recovery UI.
func (s *Services) Retry() { s.Bootstrap() }

func (s *Services) fail(err error) {
	s.mu.Lock()
	s.phase = PhaseUnavailable
	s.lastErr = err.Error()
	s.store = nil
	s.subs = nil
	s.subCount = 0
	s.mu.Unlock()
	s.notify()
}

func (s *Services) notify() {
	s.mu.Lock()
	fn := s.redraw
	s.mu.Unlock()
	if fn != nil {
		fn()
	}
}

// Close releases the store (tests / process exit).
func (s *Services) Close() error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.store == nil {
		return nil
	}
	err := s.store.Close()
	s.store = nil
	s.subs = nil
	s.subCount = 0
	s.phase = PhaseIdle
	return err
}
