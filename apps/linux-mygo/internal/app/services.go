// Package app owns process-scoped services that outlive any single window
// or page. Persistence is opened here and exposed through core interfaces.
package app

import (
	"context"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strconv"
	"sync"
	"time"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/core"
	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/downloads"
	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/feeds"
	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/persistence"
	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/platform"
	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/playback"
	lfmsync "github.com/ZTfer/LarkFM/apps/linux-mygo/internal/sync"
)

// Stage is the delivery stage currently wired into the binary.
const Stage = "L6"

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
	mu        sync.Mutex
	lifecycle sync.Mutex

	stage                 string
	phase                 Phase
	lastErr               string
	path                  string
	open                  StoreOpener
	store                 *persistence.Store
	subs                  core.SubscriptionRepository
	queue                 core.QueueRepository
	favs                  core.FavoriteRepository
	history               core.ListeningHistoryRepository
	settings              core.SettingsRepository
	searcher              core.LocalSearcher
	preview               *feeds.PreviewService
	refresh               *feeds.RefreshCoordinator
	fetcher               *feeds.Fetcher
	engine                playback.Engine
	playback              *playback.Controller
	downloads             *downloads.Coordinator
	cleanup               *downloads.Cleanup
	audioDir              string
	redraw                func()
	update                func(func())
	subCount              int
	refreshStop           chan struct{}
	refreshTicker         *time.Ticker
	prefs                 core.Prefs
	auth                  lfmsync.AuthClient
	syncRemote            lfmsync.Remote // optional test injection (MockRemote)
	syncEngine            *lfmsync.Engine
	syncSched             *lfmsync.Scheduler
	lastSyncResult        core.SyncResult
	allowPrivateDownloads bool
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

// WithEngine injects a playback engine (tests use FakeEngine).
func WithEngine(engine playback.Engine) Option {
	return func(s *Services) { s.engine = engine }
}

// WithAudioDir overrides the managed offline download directory.
func WithAudioDir(dir string) Option {
	return func(s *Services) { s.audioDir = dir }
}

// WithAuth injects an auth client (tests use FakeAuth).
func WithAuth(auth lfmsync.AuthClient) Option {
	return func(s *Services) { s.auth = auth }
}

// WithRemote injects a sync remote (tests use MockRemote).
func WithRemote(remote lfmsync.Remote) Option {
	return func(s *Services) { s.syncRemote = remote }
}

// WithPrivateDownloadsForTests allows loopback enclosure URLs used by httptest.
func WithPrivateDownloadsForTests() Option {
	return func(s *Services) { s.allowPrivateDownloads = true }
}

// NewServices builds the default process services for a desktop session.
func NewServices(opts ...Option) *Services {
	s := &Services{
		stage: Stage,
		phase: PhaseIdle,
		open:  persistence.Open,
		prefs: core.DefaultPrefs(),
	}
	for _, opt := range opts {
		opt(s)
	}
	if s.fetcher == nil {
		s.fetcher = feeds.NewFetcher()
	}
	if s.engine == nil {
		eng := playback.NewMyGoEngine()
		if dir, err := platform.PlaybackCacheDir(); err == nil {
			eng.SetCacheDir(dir)
		}
		s.engine = eng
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
	s.lifecycle.Lock()
	defer s.lifecycle.Unlock()
	_ = s.reset(PhaseLoading, "")

	s.mu.Lock()
	path := s.path
	open := s.open
	fetcher := s.fetcher
	engine := s.engine
	audioDir := s.audioDir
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

	if audioDir == "" {
		if path != ":memory:" {
			audioDir = filepath.Join(filepath.Dir(path), "audio")
		} else if dir, err := platform.AudioDir(); err == nil {
			audioDir = dir
		} else {
			_ = store.Close()
			s.fail(err)
			return
		}
	}
	fileStore, err := downloads.NewFileStore(audioDir)
	if err != nil {
		_ = store.Close()
		s.fail(err)
		return
	}
	coord := downloads.NewCoordinator(store.Downloads(), fileStore, &downloads.Transport{
		AllowPrivate: s.allowPrivateDownloads,
	})
	coord.SetOnChange(func() { s.notify() })
	if err := coord.ReconcileOnLaunch(); err != nil {
		_ = store.Close()
		s.fail(err)
		return
	}

	queue := store.Queue()
	history := store.History()
	settings := store.Settings()
	prefs := core.LoadPrefs(settings)
	ctrl := playback.NewController(engine, store.EpisodeStates())
	ctrl.AttachQueueHistory(queue, history)
	ctrl.SetQueueRemoval(func(feedKey core.FeedKey, episodeKey core.EpisodeKey) error {
		return s.removeFromQueue(store, feedKey, episodeKey)
	})
	ctrl.SetOnChange(func() { s.notify() })
	ctrl.ApplyPrefs(prefs)
	_, _ = ctrl.RestoreMostRecent()

	cleanup := downloads.NewCleanup(
		coord,
		func() *core.EpisodePlaybackIdentity {
			if cur := ctrl.Current(); cur != nil {
				cp := *cur
				return &cp
			}
			return nil
		},
		func(feedKey core.FeedKey) ([]core.EpisodeSnapshot, error) {
			return repo.ListEpisodes(feedKey, 500, 0)
		},
	)
	refreshCoord := feeds.NewRefreshCoordinator(repo, fetcher)

	s.mu.Lock()
	s.store = store
	s.subs = repo
	s.queue = queue
	s.favs = store.Favorites()
	s.history = history
	s.settings = settings
	s.searcher = store.Search()
	s.preview = &feeds.PreviewService{Fetcher: fetcher, Repo: repo}
	s.refresh = refreshCoord
	s.playback = ctrl
	s.downloads = coord
	s.cleanup = cleanup
	s.audioDir = audioDir
	s.prefs = prefs
	s.subCount = len(list)
	s.phase = PhaseReady
	s.lastErr = ""
	s.startRefreshTickerLocked(prefs.RefreshIntervalMin)
	s.wireSyncLocked(store)
	s.mu.Unlock()
	s.notify()
}

func (s *Services) wireSyncLocked(store *persistence.Store) {
	auth := s.auth
	if auth == nil {
		cfg := lfmsync.LoadConfigFromEnv()
		auth = lfmsync.NewHTTPAuth(cfg, lfmsync.NewKeyringSessionStore())
		s.auth = auth
	}
	_, _ = auth.Restore()
	var remote lfmsync.Remote
	if s.syncRemote != nil {
		remote = s.syncRemote
	} else if auth.Configured() {
		cfg := lfmsync.LoadConfigFromEnv()
		remote = lfmsync.NewPostgRESTRemote(cfg, func() (string, string, bool) {
			sess := auth.Session()
			if sess == nil || sess.AccessToken == "" {
				return "", "", false
			}
			return sess.AccessToken, sess.UserID, true
		})
	}
	lib := persistence.NewSyncLibrary(store)
	eng := lfmsync.NewEngine(auth, remote, store.Sync(), lib)
	sched := lfmsync.NewScheduler(eng)
	sched.SetOnDone(func(result core.SyncResult) {
		s.mu.Lock()
		if s.syncSched == sched {
			s.lastSyncResult = result
		}
		s.mu.Unlock()
		s.notify()
	})
	s.syncEngine = eng
	s.syncSched = sched
	if sess := auth.Session(); sess != nil {
		_ = s.prepareAccountLocked(sess.UserID)
		sched.StartPeriodic()
	}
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
	prefs := s.prefs
	s.mu.Unlock()
	if repo == nil {
		return core.SubscriptionSnapshot{}, fmt.Errorf("library not ready")
	}
	snap, err := repo.ConfirmSubscribe(
		preview.CanonicalURL,
		preview.Parsed,
		prefs.AutoDownloadDefault,
		prefs.AutoDownloadLimit,
	)
	if err != nil {
		return core.SubscriptionSnapshot{}, err
	}
	s.refreshCounts()
	return snap, nil
}

// RefreshFeed refreshes one subscription and may enqueue auto-downloads.
func (s *Services) RefreshFeed(ctx context.Context, feedKey core.FeedKey) error {
	s.mu.Lock()
	r := s.refresh
	coord := s.downloads
	s.mu.Unlock()
	if r == nil {
		return fmt.Errorf("library not ready")
	}
	result, err := r.RefreshOne(ctx, feedKey)
	if err != nil {
		s.refreshCounts()
		return err
	}
	if coord != nil {
		coord.ApplyAutoDownload(result.Subscription, result.NewlyInsertedEpisodes)
	}
	s.refreshCounts()
	return nil
}

// CancelFeed cancels a subscription (keeps catalog rows) and records a sync tombstone.
func (s *Services) CancelFeed(feedKey core.FeedKey) error {
	s.mu.Lock()
	repo := s.subs
	eng := s.syncEngine
	s.mu.Unlock()
	if repo == nil {
		return fmt.Errorf("library not ready")
	}
	if eng != nil {
		_ = eng.RecordTombstoneIfMapped(core.TombstoneSubscription, feedKey, core.EpisodeKey{})
	}
	_, err := repo.CancelSubscription(feedKey)
	s.refreshCounts()
	if err == nil {
		s.requestSyncDebounced()
	}
	return err
}

// DeleteFeed explicitly removes podcast data and managed download files.
func (s *Services) DeleteFeed(feedKey core.FeedKey) error {
	s.lifecycle.Lock()
	defer s.lifecycle.Unlock()
	s.mu.Lock()
	store, coord, eng, ctrl, settings, auth := s.store, s.downloads, s.syncEngine, s.playback, s.settings, s.auth
	s.mu.Unlock()
	if store == nil {
		return fmt.Errorf("library not ready")
	}
	userID, err := syncLibraryUser(auth, settings)
	if err != nil {
		return err
	}

	if ctrl != nil {
		if err := ctrl.StopFeed(feedKey); err != nil {
			return err
		}
	}
	if coord != nil {
		coord.PauseFeed(feedKey)
	}
	var deletion persistence.PodcastDeletion
	commit := func() error {
		var err error
		deletion, err = store.DeletePodcastForSync(feedKey, userID)
		return err
	}
	if eng != nil {
		err = eng.WithLocalMutation(commit)
	} else {
		err = commit()
	}
	if coord != nil {
		if err == nil {
			err = coord.RemoveCommittedFiles(feedKey, deletion.AssetPaths, deletion.Jobs)
			if err != nil {
				err = fmt.Errorf("podcast removed; could not clean up all audio files: %w", err)
			}
			err = errors.Join(err, coord.FinishFeedRemoval(feedKey, true))
		} else {
			err = errors.Join(err, coord.FinishFeedRemoval(feedKey, false))
		}
	}
	s.refreshCounts()
	if deletion.Result.FeedKey == feedKey {
		s.requestSyncDebounced()
	}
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

// Playback returns the global playback controller when ready.
func (s *Services) Playback() *playback.Controller {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.playback
}

// PlayEpisode starts or resumes an episode, preferring a verified local file.
func (s *Services) PlayEpisode(ep core.EpisodePlaybackIdentity) error {
	s.mu.Lock()
	ctrl := s.playback
	coord := s.downloads
	s.mu.Unlock()
	if ctrl == nil {
		return fmt.Errorf("library not ready")
	}
	if coord != nil && ep.LocalPath == "" {
		if path, err := coord.LocalAbsolutePath(ep.FeedKey, ep.EpisodeKey); err == nil && path != "" {
			ep.LocalPath = path
		}
	}
	err := ctrl.Play(ep)
	s.requestSyncDebounced()
	return err
}

// Downloads returns the download coordinator when ready.
func (s *Services) Downloads() *downloads.Coordinator {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.downloads
}

// Cleanup returns the cleanup service when ready.
func (s *Services) Cleanup() *downloads.Cleanup {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.cleanup
}

// Search runs a local title search.
func (s *Services) Search(query string) (core.SearchResult, error) {
	s.mu.Lock()
	searcher := s.searcher
	s.mu.Unlock()
	if searcher == nil {
		return core.SearchResult{}, fmt.Errorf("library not ready")
	}
	return searcher.Search(query, 50)
}

// UpdateAutoDownload updates per-podcast auto-download settings.
func (s *Services) UpdateAutoDownload(feedKey core.FeedKey, enabled bool, limit core.AutoDownloadLimit) (core.SubscriptionSnapshot, error) {
	s.mu.Lock()
	repo := s.subs
	s.mu.Unlock()
	if repo == nil {
		return core.SubscriptionSnapshot{}, fmt.Errorf("library not ready")
	}
	return repo.UpdateAutoDownload(feedKey, enabled, limit)
}

// EnqueueDownload adds one episode to the download queue.
func (s *Services) EnqueueDownload(ep core.EpisodeSnapshot) (bool, error) {
	s.mu.Lock()
	coord := s.downloads
	s.mu.Unlock()
	if coord == nil {
		return false, fmt.Errorf("library not ready")
	}
	if ep.EnclosureURL == nil {
		return false, nil
	}
	return coord.Enqueue(ep.FeedKey, ep.EpisodeKey, ep.Title, *ep.EnclosureURL)
}

// EnqueueUndownloadedBatches enqueues episodes for a feed that lack valid assets.
func (s *Services) EnqueueUndownloadedBatches(feedKey core.FeedKey) (core.BatchDownloadResult, error) {
	s.mu.Lock()
	repo := s.subs
	coord := s.downloads
	s.mu.Unlock()
	if repo == nil || coord == nil {
		return core.BatchDownloadResult{}, fmt.Errorf("library not ready")
	}
	eps, err := repo.ListEpisodes(feedKey, 200, 0)
	if err != nil {
		return core.BatchDownloadResult{}, err
	}
	var pending []core.EpisodeSnapshot
	for _, ep := range eps {
		path, _ := coord.LocalAbsolutePath(ep.FeedKey, ep.EpisodeKey)
		if path != "" {
			continue
		}
		pending = append(pending, ep)
	}
	return coord.EnqueueBatch(pending), nil
}

// PausePlayback pauses and persists position.
func (s *Services) PausePlayback() error {
	s.mu.Lock()
	ctrl := s.playback
	s.mu.Unlock()
	if ctrl == nil {
		return nil
	}
	return ctrl.Pause()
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

func (s *Services) requestSyncDebounced() {
	s.mu.Lock()
	sched := s.syncSched
	s.mu.Unlock()
	if sched != nil {
		sched.RequestSync()
	}
}

// AuthConfigured reports whether Supabase credentials are present.
func (s *Services) AuthConfigured() bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.auth != nil && s.auth.Configured()
}

// AuthSession returns the current session snapshot.
func (s *Services) AuthSession() *lfmsync.Session {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.auth == nil {
		return nil
	}
	return s.auth.Session()
}

// SignInEmail authenticates and starts periodic sync.
func (s *Services) SignInEmail(ctx context.Context, email, password string) error {
	s.lifecycle.Lock()
	defer s.lifecycle.Unlock()
	s.mu.Lock()
	auth := s.auth
	sched := s.syncSched
	s.mu.Unlock()
	if auth == nil {
		return fmt.Errorf("auth not ready")
	}
	if sched != nil {
		sched.StopPeriodic()
	}
	sess, err := auth.SignInEmail(ctx, email, password)
	if err != nil {
		return err
	}
	if sess == nil {
		return nil
	}
	if err := s.prepareAccount(sess.UserID); err != nil {
		return err
	}
	if sched != nil {
		sched.StartPeriodic()
	}
	s.notify()
	return nil
}

// SignUpEmail registers then starts periodic sync.
func (s *Services) SignUpEmail(ctx context.Context, email, password string) error {
	s.lifecycle.Lock()
	defer s.lifecycle.Unlock()
	s.mu.Lock()
	auth := s.auth
	sched := s.syncSched
	s.mu.Unlock()
	if auth == nil {
		return fmt.Errorf("auth not ready")
	}
	if sched != nil {
		sched.StopPeriodic()
	}
	sess, err := auth.SignUpEmail(ctx, email, password)
	if err != nil {
		return err
	}
	if sess == nil {
		return nil
	}
	if err := s.prepareAccount(sess.UserID); err != nil {
		return err
	}
	if sched != nil {
		sched.StartPeriodic()
	}
	s.notify()
	return nil
}

// SignOut stops sync and clears the session. The local library and its
// account-scoped sync bookkeeping are retained for the next sign-in.
func (s *Services) SignOut(ctx context.Context) error {
	s.lifecycle.Lock()
	defer s.lifecycle.Unlock()
	s.mu.Lock()
	auth := s.auth
	sched := s.syncSched
	s.mu.Unlock()
	if sched != nil {
		sched.StopPeriodic()
	}
	if auth != nil {
		if err := auth.SignOut(ctx); err != nil {
			s.notify()
			return err
		}
	}
	s.notify()
	return nil
}

// prepareAccount detects account switch and updates the last-user marker.
func (s *Services) prepareAccount(userID string) error {
	s.mu.Lock()
	err := s.prepareAccountLocked(userID)
	s.mu.Unlock()
	return err
}

// prepareAccountLocked is used when s.mu is already held (e.g. wireSyncLocked).
func (s *Services) prepareAccountLocked(userID string) error {
	if userID == "" {
		return nil
	}
	prev := ""
	if s.settings != nil {
		if v, ok, err := s.settings.Get(core.SettingLastUserID); err == nil && ok {
			prev = v
		}
	}
	if prev != "" && prev != userID && s.syncEngine != nil {
		if err := s.syncEngine.ClearUserLibraryState(); err != nil {
			return err
		}
		if s.subs != nil {
			if list, err := s.subs.ListSubscriptions(true); err == nil {
				s.subCount = len(list)
			}
		}
	}
	if s.settings != nil {
		return s.settings.Set(core.SettingLastUserID, userID)
	}
	return nil
}

// SyncNow runs a manual sync cycle.
func (s *Services) SyncNow() core.SyncResult {
	s.mu.Lock()
	sched := s.syncSched
	eng := s.syncEngine
	s.mu.Unlock()
	if sched != nil {
		return sched.SyncNow()
	}
	if eng != nil {
		return eng.Sync()
	}
	return core.SyncResult{Status: core.SyncSkipped, Error: "sync not ready"}
}

// LastSyncResult returns the most recent sync outcome.
func (s *Services) LastSyncResult() core.SyncResult {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.lastSyncResult
}

// LastSyncTime returns the persisted cursor for the current user.
func (s *Services) LastSyncTime() (*time.Time, error) {
	s.mu.Lock()
	eng := s.syncEngine
	s.mu.Unlock()
	if eng == nil {
		return nil, nil
	}
	return eng.LastSyncTime()
}

func (s *Services) fail(err error) {
	_ = s.reset(PhaseUnavailable, err.Error())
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
	s.lifecycle.Lock()
	defer s.lifecycle.Unlock()
	return s.reset(PhaseIdle, "")
}

// reset detaches the old services before draining sync and closing the store.
// The lifecycle mutex serializes replacement with authentication and shutdown.
func (s *Services) reset(phase Phase, message string) error {
	s.mu.Lock()
	s.stopRefreshTickerLocked()
	sched := s.syncSched
	s.syncSched = nil
	s.syncEngine = nil
	playbackCtrl := s.playback
	s.playback = nil
	s.downloads = nil
	s.cleanup = nil
	s.searcher = nil
	store := s.store
	s.store = nil
	s.subs = nil
	s.queue = nil
	s.favs = nil
	s.history = nil
	s.settings = nil
	s.preview = nil
	s.refresh = nil
	s.subCount = 0
	s.phase = phase
	s.lastErr = message
	s.mu.Unlock()

	// Stop sync outside the Services mutex: onDone callbacks also take that lock.
	if sched != nil {
		sched.StopPeriodic()
	}
	if playbackCtrl != nil {
		_ = playbackCtrl.Close()
	}
	if store == nil {
		return nil
	}
	return store.Close()
}

// Queue returns the queue repository when ready.
func (s *Services) Queue() core.QueueRepository {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.queue
}

// Favorites returns the favorites repository when ready.
func (s *Services) Favorites() core.FavoriteRepository {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.favs
}

// History returns the listening-history repository when ready.
func (s *Services) History() core.ListeningHistoryRepository {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.history
}

// Prefs returns the current preference snapshot.
func (s *Services) Prefs() core.Prefs {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.prefs
}

// SetContinuousPlay persists and applies the preference.
func (s *Services) SetContinuousPlay(enabled bool) error {
	s.mu.Lock()
	ctrl := s.playback
	settings := s.settings
	s.prefs.ContinuousPlay = enabled
	s.mu.Unlock()
	if ctrl != nil {
		ctrl.SetContinuousPlay(enabled)
	}
	if settings == nil {
		return nil
	}
	v := "1"
	if !enabled {
		v = "0"
	}
	return settings.Set(core.SettingContinuousPlay, v)
}

// SetPlaybackRate persists and applies playback speed.
func (s *Services) SetPlaybackRate(rate float64) error {
	rate = core.NormalizePlaybackRate(rate)
	s.mu.Lock()
	ctrl := s.playback
	settings := s.settings
	s.prefs.PlaybackRate = rate
	s.mu.Unlock()
	if ctrl != nil {
		ctrl.SetRate(rate)
	}
	if settings == nil {
		return nil
	}
	return settings.Set(core.SettingPlaybackRate, strconv.FormatFloat(rate, 'f', -1, 64))
}

// SetSkipSeconds persists skip lengths.
func (s *Services) SetSkipSeconds(back, forward int) error {
	back = core.NormalizeSkipSeconds(back, 15)
	forward = core.NormalizeSkipSeconds(forward, 30)
	s.mu.Lock()
	ctrl := s.playback
	settings := s.settings
	s.prefs.SkipBackSec = back
	s.prefs.SkipForwardSec = forward
	s.mu.Unlock()
	if ctrl != nil {
		ctrl.SetSkipSeconds(back, forward)
	}
	if settings == nil {
		return nil
	}
	if err := settings.Set(core.SettingSkipBackSec, strconv.Itoa(back)); err != nil {
		return err
	}
	return settings.Set(core.SettingSkipForwardSec, strconv.Itoa(forward))
}

// SetRefreshIntervalMinutes persists auto-refresh interval (0 = off).
func (s *Services) SetRefreshIntervalMinutes(minutes int) error {
	minutes = core.NormalizeRefreshInterval(minutes)
	s.mu.Lock()
	settings := s.settings
	s.prefs.RefreshIntervalMin = minutes
	s.startRefreshTickerLocked(minutes)
	s.mu.Unlock()
	if settings == nil {
		return nil
	}
	return settings.Set(core.SettingRefreshIntervalMin, strconv.Itoa(minutes))
}

// SetAutoDownloadDefaults persists defaults for new subscriptions.
func (s *Services) SetAutoDownloadDefaults(enabled bool, limit core.AutoDownloadLimit) error {
	limit = core.NormalizeAutoDownloadLimit(int(limit))
	s.mu.Lock()
	settings := s.settings
	s.prefs.AutoDownloadDefault = enabled
	s.prefs.AutoDownloadLimit = limit
	s.mu.Unlock()
	if settings == nil {
		return nil
	}
	v := "0"
	if enabled {
		v = "1"
	}
	if err := settings.Set(core.SettingAutoDownloadDefault, v); err != nil {
		return err
	}
	return settings.Set(core.SettingAutoDownloadLimit, strconv.Itoa(int(limit)))
}

// ExportDiagnostics writes a sanitized diagnostics file and returns its path.
func (s *Services) ExportDiagnostics() (string, error) {
	s.mu.Lock()
	phase := string(s.phase)
	prefs := s.prefs
	path := s.path
	ctrl := s.playback
	coord := s.downloads
	s.mu.Unlock()

	jobCount, assetCount := 0, 0
	if coord != nil {
		jobCount = len(coord.Jobs())
		assetCount = len(coord.Assets())
	}
	continuous := prefs.ContinuousPlay
	if ctrl != nil {
		continuous = ctrl.ContinuousPlay()
	}
	body := fmt.Sprintf(`LarkFM Diagnostics
exportedAt: %s
stage: %s
phase: %s
libraryPathPresent: %t
downloadJobs: %d
downloadAssets: %d
refreshIntervalMin: %d
continuousPlay: %t
autoDownloadDefault: %t
autoDownloadLimit: %d
playbackRate: %g
skipBackSec: %d
skipForwardSec: %d
`,
		time.Now().UTC().Format(time.RFC3339),
		Stage,
		phase,
		path != "",
		jobCount,
		assetCount,
		prefs.RefreshIntervalMin,
		continuous,
		prefs.AutoDownloadDefault,
		int(prefs.AutoDownloadLimit),
		prefs.PlaybackRate,
		prefs.SkipBackSec,
		prefs.SkipForwardSec,
	)

	dir := filepath.Dir(path)
	if path == "" || path == ":memory:" {
		var err error
		dir, err = platform.DataDir()
		if err != nil {
			return "", err
		}
	}
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return "", err
	}
	name := fmt.Sprintf("diagnostics-%s.txt", time.Now().UTC().Format("20060102-150405"))
	out := filepath.Join(dir, name)
	if err := os.WriteFile(out, []byte(body), 0o644); err != nil {
		return "", err
	}
	return out, nil
}

func (s *Services) startRefreshTickerLocked(minutes int) {
	s.stopRefreshTickerLocked()
	if minutes <= 0 || s.refresh == nil {
		return
	}
	stop := make(chan struct{})
	ticker := time.NewTicker(time.Duration(minutes) * time.Minute)
	s.refreshStop = stop
	s.refreshTicker = ticker
	go func() {
		for {
			select {
			case <-stop:
				return
			case <-ticker.C:
				ctx, cancel := context.WithTimeout(context.Background(), 10*time.Minute)
				_ = s.refreshAllActive(ctx)
				cancel()
			}
		}
	}()
}

func (s *Services) refreshAllActive(ctx context.Context) error {
	s.mu.Lock()
	repo := s.subs
	s.mu.Unlock()
	if repo == nil {
		return fmt.Errorf("library not ready")
	}
	list, err := repo.ListSubscriptions(false)
	if err != nil {
		return err
	}
	for _, sub := range list {
		if err := ctx.Err(); err != nil {
			return err
		}
		_ = s.RefreshFeed(ctx, sub.FeedKey)
	}
	return nil
}

func (s *Services) stopRefreshTickerLocked() {
	if s.refreshStop != nil {
		close(s.refreshStop)
		s.refreshStop = nil
	}
	if s.refreshTicker != nil {
		s.refreshTicker.Stop()
		s.refreshTicker = nil
	}
}

// PlayNext queues an episode after the current item.
func (s *Services) PlayNext(ep core.EpisodeSnapshot) (core.QueueInsertResult, error) {
	s.mu.Lock()
	queue := s.queue
	s.mu.Unlock()
	if queue == nil {
		return "", fmt.Errorf("library not ready")
	}
	return queue.PlayNext(queueEntryFromEpisode(ep))
}

// AddToEnd appends an episode to the queue.
func (s *Services) AddToEnd(ep core.EpisodeSnapshot) (core.QueueInsertResult, error) {
	s.mu.Lock()
	queue := s.queue
	s.mu.Unlock()
	if queue == nil {
		return "", fmt.Errorf("library not ready")
	}
	return queue.AddToEnd(queueEntryFromEpisode(ep))
}

// RemoveFromQueue removes a queue entry and records a sync tombstone when mapped.
func (s *Services) RemoveFromQueue(feedKey core.FeedKey, episodeKey core.EpisodeKey) error {
	return s.removeFromQueue(nil, feedKey, episodeKey)
}

func (s *Services) removeFromQueue(expectedStore *persistence.Store, feedKey core.FeedKey, episodeKey core.EpisodeKey) error {
	s.mu.Lock()
	store, auth, settings := s.store, s.auth, s.settings
	s.mu.Unlock()
	if store == nil || (expectedStore != nil && expectedStore != store) {
		return fmt.Errorf("library not ready")
	}
	userID, err := syncLibraryUser(auth, settings)
	if err != nil {
		return err
	}
	if err := store.RemoveQueueEntryForSync(feedKey, episodeKey, userID); err != nil {
		return err
	}
	s.requestSyncDebounced()
	return nil
}

func syncLibraryUser(auth lfmsync.AuthClient, settings core.SettingsRepository) (string, error) {
	if auth != nil {
		if session := auth.Session(); session != nil {
			return session.UserID, nil
		}
	}
	if settings != nil {
		userID, _, err := settings.Get(core.SettingLastUserID)
		return userID, err
	}
	return "", nil
}

// RemoveFavorite removes a favorite and records a sync tombstone when mapped.
func (s *Services) RemoveFavorite(feedKey core.FeedKey, episodeKey core.EpisodeKey) error {
	s.mu.Lock()
	favs := s.favs
	eng := s.syncEngine
	s.mu.Unlock()
	if favs == nil {
		return fmt.Errorf("library not ready")
	}
	if eng != nil {
		_ = eng.RecordTombstoneIfMapped(core.TombstoneFavorite, feedKey, episodeKey)
	}
	if err := favs.RemoveFavorite(feedKey, episodeKey); err != nil {
		return err
	}
	s.requestSyncDebounced()
	return nil
}

// ToggleFavorite adds or removes a favorite for the episode.
func (s *Services) ToggleFavorite(ep core.EpisodeSnapshot) error {
	s.mu.Lock()
	favs := s.favs
	s.mu.Unlock()
	if favs == nil {
		return fmt.Errorf("library not ready")
	}
	ok, err := favs.IsFavorite(ep.FeedKey, ep.EpisodeKey)
	if err != nil {
		return err
	}
	if ok {
		s.mu.Lock()
		eng := s.syncEngine
		s.mu.Unlock()
		if eng != nil {
			_ = eng.RecordTombstoneIfMapped(core.TombstoneFavorite, ep.FeedKey, ep.EpisodeKey)
		}
		if err := favs.RemoveFavorite(ep.FeedKey, ep.EpisodeKey); err != nil {
			return err
		}
		s.requestSyncDebounced()
		return nil
	}
	if err := favs.AddFavorite(core.FavoriteSnapshot{
		FeedKey:      ep.FeedKey,
		EpisodeKey:   ep.EpisodeKey,
		Title:        ep.Title,
		EnclosureURL: ep.EnclosureURL,
		DurationMs:   ep.DurationMs,
	}); err != nil {
		return err
	}
	s.requestSyncDebounced()
	return nil
}

// ClearHistory clears listening history without touching progress.
func (s *Services) ClearHistory() error {
	s.mu.Lock()
	history := s.history
	s.mu.Unlock()
	if history == nil {
		return fmt.Errorf("library not ready")
	}
	if err := history.ClearHistory(); err != nil {
		return err
	}
	s.requestSyncDebounced()
	return nil
}

func queueEntryFromEpisode(ep core.EpisodeSnapshot) core.QueueEntrySnapshot {
	return core.QueueEntrySnapshot{
		FeedKey:      ep.FeedKey,
		EpisodeKey:   ep.EpisodeKey,
		Title:        ep.Title,
		EnclosureURL: ep.EnclosureURL,
		DurationMs:   ep.DurationMs,
		SortIndex:    0,
	}
}
