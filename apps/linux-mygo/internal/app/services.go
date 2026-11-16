// Package app owns process-scoped services that outlive any single window
// or page. Persistence is opened here and exposed through core interfaces.
package app

import (
	"context"
	"fmt"
	"sync"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/core"
	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/feeds"
	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/persistence"
	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/platform"
)

// Stage is the delivery stage currently wired into the binary.
const Stage = "L2"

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

	stage   string
	phase   Phase
	lastErr string
	path    string
	open    StoreOpener
	store   *persistence.Store
	subs    core.SubscriptionRepository
	preview *feeds.PreviewService
	refresh *feeds.RefreshCoordinator
	fetcher *feeds.Fetcher
	redraw  func()
	update  func(func())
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

// WithFetcher injects a custom HTTP fetcher (tests).
func WithFetcher(f *feeds.Fetcher) Option {
	return func(s *Services) { s.fetcher = f }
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
	if s.fetcher == nil {
		s.fetcher = feeds.NewFetcher()
	}
	if s.path == "" {
		path, err := platform.LibraryDBPath()
		if err != nil {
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

// SetUpdate registers Window.Update for applying model changes on the UI thread.
func (s *Services) SetUpdate(fn func(func())) {
	s.mu.Lock()
	s.update = fn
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
		s.preview = nil
		s.refresh = nil
		s.subCount = 0
	}
	path := s.path
	open := s.open
	fetcher := s.fetcher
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
	s.preview = &feeds.PreviewService{Fetcher: fetcher, Repo: repo}
	s.refresh = feeds.NewRefreshCoordinator(repo, fetcher)
	s.subCount = len(list)
	s.phase = PhaseReady
	s.lastErr = ""
	s.mu.Unlock()
	s.notify()
}

// Retry is an alias of Bootstrap for recovery UI.
func (s *Services) Retry() { s.Bootstrap() }

// PreviewFeed fetches and parses without writing.
func (s *Services) PreviewFeed(ctx context.Context, rawURL string) (core.FeedPreview, error) {
	s.mu.Lock()
	p := s.preview
	s.mu.Unlock()
	if p == nil {
		return core.FeedPreview{}, fmt.Errorf("library not ready")
	}
	return p.Preview(ctx, rawURL)
}

// ConfirmPreview persists a preview as an active subscription.
func (s *Services) ConfirmPreview(preview core.FeedPreview) (core.SubscriptionSnapshot, error) {
	s.mu.Lock()
	repo := s.subs
	s.mu.Unlock()
	if repo == nil {
		return core.SubscriptionSnapshot{}, fmt.Errorf("library not ready")
	}
	snap, err := repo.ConfirmSubscribe(preview.CanonicalURL, preview.Parsed)
	if err != nil {
		return core.SubscriptionSnapshot{}, err
	}
	s.refreshCounts()
	return snap, nil
}

// RefreshFeed refreshes one subscription.
func (s *Services) RefreshFeed(ctx context.Context, feedKey core.FeedKey) error {
	s.mu.Lock()
	r := s.refresh
	s.mu.Unlock()
	if r == nil {
		return fmt.Errorf("library not ready")
	}
	_, err := r.RefreshOne(ctx, feedKey)
	s.refreshCounts()
	return err
}

// CancelFeed cancels a subscription (keeps catalog rows).
func (s *Services) CancelFeed(feedKey core.FeedKey) error {
	s.mu.Lock()
	repo := s.subs
	s.mu.Unlock()
	if repo == nil {
		return fmt.Errorf("library not ready")
	}
	_, err := repo.CancelSubscription(feedKey)
	s.refreshCounts()
	return err
}

// DeleteFeed explicitly removes podcast data.
func (s *Services) DeleteFeed(feedKey core.FeedKey) error {
	s.mu.Lock()
	repo := s.subs
	s.mu.Unlock()
	if repo == nil {
		return fmt.Errorf("library not ready")
	}
	_, err := repo.DeletePodcast(feedKey)
	s.refreshCounts()
	return err
}

// ListActiveSubscriptions returns active subscriptions for the shell.
func (s *Services) ListActiveSubscriptions() ([]core.SubscriptionSnapshot, error) {
	s.mu.Lock()
	repo := s.subs
	s.mu.Unlock()
	if repo == nil {
		return nil, fmt.Errorf("library not ready")
	}
	return repo.ListSubscriptions(false)
}

// RunOnUI runs fn on the UI thread when Update is configured; otherwise runs inline.
func (s *Services) RunOnUI(fn func()) {
	s.mu.Lock()
	update := s.update
	s.mu.Unlock()
	if update != nil {
		update(fn)
		return
	}
	fn()
}

func (s *Services) refreshCounts() {
	s.mu.Lock()
	repo := s.subs
	s.mu.Unlock()
	if repo == nil {
		return
	}
	list, err := repo.ListSubscriptions(true)
	if err != nil {
		return
	}
	s.mu.Lock()
	s.subCount = len(list)
	s.mu.Unlock()
	s.notify()
}

func (s *Services) fail(err error) {
	s.mu.Lock()
	s.phase = PhaseUnavailable
	s.lastErr = err.Error()
	s.store = nil
	s.subs = nil
	s.preview = nil
	s.refresh = nil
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
	s.preview = nil
	s.refresh = nil
	s.subCount = 0
	s.phase = PhaseIdle
	return err
}
