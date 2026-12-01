package app

import (
	"context"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"runtime"
	"sync/atomic"
	"testing"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/core"
	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/feeds"
	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/playback"
	lfmsync "github.com/ZTfer/LarkFM/apps/linux-mygo/internal/sync"
)

func TestServicesSubscribePlayPrefsSearchDownloadAuth(t *testing.T) {
	dir := t.TempDir()
	libPath := filepath.Join(dir, "library.sqlite")
	audioDir := filepath.Join(dir, "audio")

	xml := readFeedFixture(t, "feed-basic-rss20")
	feedSrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/rss+xml")
		_, _ = w.Write(xml)
	}))
	defer feedSrv.Close()

	audioSrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "audio/mpeg")
		_, _ = w.Write([]byte("fake-audio-bytes"))
	}))
	defer audioSrv.Close()

	fetcher := feeds.NewFetcher()
	fetcher.AllowPrivate = true
	fetcher.Client = feedSrv.Client()

	auth := &lfmsync.FakeAuth{}
	remote := &lfmsync.MockRemote{}
	s := NewServices(
		WithStorePath(libPath),
		WithAudioDir(audioDir),
		WithEngine(playback.NewFakeEngine()),
		WithFetcher(fetcher),
		WithPrivateDownloadsForTests(),
		WithAuth(auth),
		WithRemote(remote),
	)
	defer s.Close()

	var redraws atomic.Int32
	s.SetRedraw(func() { redraws.Add(1) })
	s.SetUpdate(func(fn func()) { fn() })
	s.Bootstrap()
	if s.Phase() != PhaseReady {
		t.Fatalf("phase %s err %s", s.Phase(), s.LastError())
	}
	if s.LibraryPath() != libPath {
		t.Fatalf("path %s", s.LibraryPath())
	}
	if !s.AuthConfigured() {
		t.Fatal("auth should be configured via FakeAuth")
	}

	ctx := context.Background()
	preview, err := s.PreviewFeed(ctx, feedSrv.URL+"/podcast.xml")
	if err != nil {
		t.Fatal(err)
	}
	if preview.Parsed.Title != "Basic Show" {
		t.Fatalf("preview title %q", preview.Parsed.Title)
	}
	if s.SubscriptionCount() != 0 {
		t.Fatal("preview must not write subscriptions")
	}

	snap, err := s.ConfirmPreview(preview)
	if err != nil {
		t.Fatal(err)
	}
	if s.SubscriptionCount() != 1 {
		t.Fatalf("count %d", s.SubscriptionCount())
	}
	list, err := s.ListActiveSubscriptions()
	if err != nil || len(list) != 1 {
		t.Fatalf("list %v %v", list, err)
	}

	eps, err := s.Subscriptions().ListEpisodes(snap.FeedKey, 10, 0)
	if err != nil || len(eps) < 1 {
		t.Fatalf("eps %v %v", eps, err)
	}
	ep := eps[0]
	if ep.EnclosureURL != nil {
		u := audioSrv.URL + "/ep.mp3"
		ep.EnclosureURL = &u
	}

	if res, err := s.PlayNext(ep); err != nil || res != core.QueueInserted {
		t.Fatalf("play next %v %v", res, err)
	}
	if res, err := s.AddToEnd(ep); err != nil || res != core.QueueAlreadyQueued {
		t.Fatalf("add end dup %v %v", res, err)
	}
	if err := s.ToggleFavorite(ep); err != nil {
		t.Fatal(err)
	}
	favs, err := s.Favorites().ListFavorites()
	if err != nil || len(favs) != 1 {
		t.Fatalf("favs %v %v", favs, err)
	}

	enc := ""
	if ep.EnclosureURL != nil {
		enc = *ep.EnclosureURL
	}
	if err := s.PlayEpisode(core.EpisodePlaybackIdentity{
		FeedKey:      ep.FeedKey,
		EpisodeKey:   ep.EpisodeKey,
		Title:        ep.Title,
		EnclosureURL: enc,
	}); err != nil {
		t.Fatal(err)
	}
	if err := s.PausePlayback(); err != nil {
		t.Fatal(err)
	}

	if err := s.SetContinuousPlay(true); err != nil {
		t.Fatal(err)
	}
	if err := s.SetPlaybackRate(1.5); err != nil {
		t.Fatal(err)
	}
	if err := s.SetSkipSeconds(10, 30); err != nil {
		t.Fatal(err)
	}
	if err := s.SetRefreshIntervalMinutes(0); err != nil {
		t.Fatal(err)
	}
	if err := s.SetAutoDownloadDefaults(true, core.AutoDownloadThree); err != nil {
		t.Fatal(err)
	}
	prefs := s.Prefs()
	if !prefs.ContinuousPlay || prefs.PlaybackRate != 1.5 || prefs.SkipBackSec != 10 || prefs.SkipForwardSec != 30 {
		t.Fatalf("prefs %#v", prefs)
	}
	if !prefs.AutoDownloadDefault || prefs.AutoDownloadLimit != core.AutoDownloadThree {
		t.Fatalf("auto prefs %#v", prefs)
	}

	search, err := s.Search("Episode")
	if err != nil || len(search.Episodes) == 0 {
		t.Fatalf("search %#v %v", search, err)
	}

	if _, err := s.UpdateAutoDownload(snap.FeedKey, true, core.AutoDownloadThree); err != nil {
		t.Fatal(err)
	}
	added, err := s.EnqueueDownload(ep)
	if err != nil || !added {
		t.Fatalf("enqueue %v %v", added, err)
	}
	batch, err := s.EnqueueUndownloadedBatches(snap.FeedKey)
	if err != nil {
		t.Fatal(err)
	}
	_ = batch
	if s.Cleanup() == nil || s.Queue() == nil || s.History() == nil {
		t.Fatal("nil accessors")
	}

	ran := false
	s.RunOnUI(func() { ran = true })
	if !ran {
		t.Fatal("RunOnUI")
	}

	skipped := s.SyncNow()
	if skipped.Status != core.SyncSkipped {
		t.Fatalf("logged-out sync %#v", skipped)
	}
	if err := s.SignInEmail(ctx, "a@b.c", "x"); err != nil {
		t.Fatal(err)
	}
	if s.AuthSession() == nil || s.AuthSession().Email != "a@b.c" {
		t.Fatalf("session %#v", s.AuthSession())
	}
	if result := s.SyncNow(); result.Status == core.SyncSkipped {
		waitForSuccessfulSync(t, s)
	} else if result.Status != core.SyncSuccess {
		t.Fatalf("sync %#v", result)
	}
	if _, err := s.LastSyncTime(); err != nil {
		t.Fatal(err)
	}

	if err := s.RefreshFeed(ctx, snap.FeedKey); err != nil {
		t.Fatal(err)
	}
	if err := s.CancelFeed(snap.FeedKey); err != nil {
		t.Fatal(err)
	}
	active, err := s.ListActiveSubscriptions()
	if err != nil || len(active) != 0 {
		t.Fatalf("after cancel %v %v", active, err)
	}
	snap2, err := s.ConfirmPreview(preview)
	if err != nil {
		t.Fatal(err)
	}
	if err := s.ClearHistory(); err != nil {
		t.Fatal(err)
	}

	// A failed sync must leave pending deletes available at the next login.
	s.syncSched.StopPeriodic()
	userID := s.AuthSession().UserID
	if err := s.store.Sync().RecordTombstone(core.TombstoneQueue, "pending-episode", userID); err != nil {
		t.Fatal(err)
	}
	beforeOut := s.SubscriptionCount()
	if err := s.SignOut(ctx); err != nil {
		t.Fatal(err)
	}
	if s.AuthSession() != nil {
		t.Fatal("session should clear")
	}
	if s.SubscriptionCount() != beforeOut {
		t.Fatalf("logout must not wipe library: before=%d after=%d", beforeOut, s.SubscriptionCount())
	}
	pending, err := s.store.Sync().PendingTombstones(core.TombstoneQueue, userID)
	if err != nil || len(pending) != 1 || pending[0] != "pending-episode" {
		t.Fatalf("logout discarded pending deletes: %v, %v", pending, err)
	}
	if err := s.DeleteFeed(snap2.FeedKey); err != nil {
		t.Fatal(err)
	}
	if s.SubscriptionCount() != 0 {
		t.Fatalf("after delete count %d", s.SubscriptionCount())
	}
	if redraws.Load() == 0 {
		t.Fatal("expected redraw notifications")
	}
}

func TestServicesNotReadyErrors(t *testing.T) {
	s := NewServices(WithStorePath(filepath.Join(t.TempDir(), "missing-open.sqlite")), WithEngine(playback.NewFakeEngine()))
	defer s.Close()
	// Idle — not bootstrapped.
	if _, err := s.PreviewFeed(context.Background(), "https://example.com/f"); err == nil {
		t.Fatal("expected not ready")
	}
	if _, err := s.ConfirmPreview(core.FeedPreview{}); err == nil {
		t.Fatal("expected not ready")
	}
	if err := s.RefreshFeed(context.Background(), core.FeedKey{Raw: "x"}); err == nil {
		t.Fatal("expected not ready")
	}
	if _, err := s.Search("q"); err == nil {
		t.Fatal("expected not ready")
	}
	if err := s.PlayEpisode(core.EpisodePlaybackIdentity{}); err == nil {
		t.Fatal("expected not ready")
	}
	if _, err := s.EnqueueDownload(core.EpisodeSnapshot{}); err == nil {
		t.Fatal("expected not ready")
	}
	res := s.SyncNow()
	if res.Status != core.SyncSkipped {
		t.Fatalf("%#v", res)
	}
}

func readFeedFixture(t *testing.T, id string) []byte {
	t.Helper()
	_, file, _, ok := runtime.Caller(0)
	if !ok {
		t.Fatal("caller")
	}
	root := filepath.Clean(filepath.Join(filepath.Dir(file), "..", "..", "..", ".."))
	data, err := os.ReadFile(filepath.Join(root, "packages", "contracts", "feeds", "native-v1", "fixtures", id, "input.xml"))
	if err != nil {
		t.Fatal(err)
	}
	return data
}
