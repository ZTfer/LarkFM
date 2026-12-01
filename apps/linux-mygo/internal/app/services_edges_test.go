package app

import (
	"context"
	"database/sql"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"sync"
	"testing"
	"time"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/core"
	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/feeds"
	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/playback"
	lfmsync "github.com/ZTfer/LarkFM/apps/linux-mygo/internal/sync"
)

func TestServicesSignUpLastSyncResultRefreshAll(t *testing.T) {
	dir := t.TempDir()
	xml := readFeedFixture(t, "feed-basic-rss20")
	feedSrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		_, _ = w.Write(xml)
	}))
	defer feedSrv.Close()

	fetcher := feeds.NewFetcher()
	fetcher.AllowPrivate = true
	fetcher.Client = feedSrv.Client()
	auth := &lfmsync.FakeAuth{}
	remote := &lfmsync.MockRemote{}
	s := NewServices(
		WithStorePath(filepath.Join(dir, "library.sqlite")),
		WithAudioDir(filepath.Join(dir, "audio")),
		WithEngine(playback.NewFakeEngine()),
		WithFetcher(fetcher),
		WithAuth(auth),
		WithRemote(remote),
	)
	defer s.Close()
	s.Bootstrap()

	ctx := context.Background()
	if err := s.SignUpEmail(ctx, "new@b.c", "pw"); err != nil {
		t.Fatal(err)
	}
	if s.AuthSession() == nil {
		t.Fatal("session")
	}
	if result := s.SyncNow(); result.Status != core.SyncSuccess && result.Status != core.SyncSkipped {
		t.Fatalf("%#v", result)
	}
	waitForSuccessfulSync(t, s)

	preview, err := s.PreviewFeed(ctx, feedSrv.URL+"/f.xml")
	if err != nil {
		t.Fatal(err)
	}
	if _, err := s.ConfirmPreview(preview); err != nil {
		t.Fatal(err)
	}
	if err := s.refreshAllActive(ctx); err != nil {
		t.Fatal(err)
	}
}

func waitForSuccessfulSync(t *testing.T, s *Services) {
	t.Helper()
	deadline := time.Now().Add(2 * time.Second)
	for time.Now().Before(deadline) {
		if s.LastSyncResult().Status == core.SyncSuccess {
			return
		}
		time.Sleep(10 * time.Millisecond)
	}
	t.Fatalf("LastSyncResult %#v", s.LastSyncResult())
}

type syncDuringBootstrapRemote struct {
	lfmsync.MockRemote
	entered chan struct{}
	release chan struct{}
	once    sync.Once
}

func (r *syncDuringBootstrapRemote) FetchPodcastsUpdatedAfter(after *time.Time) ([]map[string]any, error) {
	r.once.Do(func() {
		close(r.entered)
		<-r.release
	})
	return r.MockRemote.FetchPodcastsUpdatedAfter(after)
}

func TestRetryDrainsSyncCompletionBeforeReplacingStore(t *testing.T) {
	remote := &syncDuringBootstrapRemote{entered: make(chan struct{}), release: make(chan struct{})}
	var releaseOnce sync.Once
	release := func() { releaseOnce.Do(func() { close(remote.release) }) }
	services := NewServices(
		WithStorePath(filepath.Join(t.TempDir(), "library.sqlite")),
		WithEngine(playback.NewFakeEngine()),
		WithAuth(&lfmsync.FakeAuth{}),
		WithRemote(remote),
	)
	services.Bootstrap()
	defer func() {
		release()
		drained := make(chan struct{})
		go func() { _ = services.Close(); close(drained) }()
		select {
		case <-drained:
		case <-time.After(2 * time.Second):
			t.Error("services did not close")
		}
	}()
	if err := services.SignInEmail(context.Background(), "reader@example.test", "unused"); err != nil {
		t.Fatal(err)
	}
	select {
	case <-remote.entered:
	case <-time.After(2 * time.Second):
		t.Fatal("initial sync did not start")
	}
	retried := make(chan struct{})
	go func() { services.Retry(); close(retried) }()
	loading := make(chan struct{})
	go func() {
		deadline := time.Now().Add(2 * time.Second)
		for time.Now().Before(deadline) {
			if services.Phase() == PhaseLoading {
				close(loading)
				return
			}
			time.Sleep(time.Millisecond)
		}
	}()
	select {
	case <-loading:
	case <-time.After(2 * time.Second):
		t.Fatal("retry held the service lock while draining sync")
	}
	release()
	select {
	case <-retried:
		if services.Phase() != PhaseReady {
			t.Fatalf("phase = %s", services.Phase())
		}
	case <-time.After(2 * time.Second):
		t.Fatal("retry deadlocked waiting on its sync completion callback")
	}
}

func TestDeleteFeedCommitsBeforeRemovingFilesOrRecordingTombstones(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "library.sqlite")
	s := NewServices(WithStorePath(path), WithAudioDir(filepath.Join(dir, "audio")), WithEngine(playback.NewFakeEngine()))
	s.Bootstrap()
	defer s.Close()
	if s.Phase() != PhaseReady {
		t.Fatal(s.LastError())
	}
	sub, err := s.store.Subscriptions().UpsertFeedAndSubscribe("https://example.test/feed", "Example", nil)
	if err != nil {
		t.Fatal(err)
	}
	const userID, cloudID = "user", "podcast"
	if err := s.settings.Set(core.SettingLastUserID, userID); err != nil {
		t.Fatal(err)
	}
	if err := s.store.Sync().UpsertPodcastMap(core.CloudPodcastMap{FeedKey: sub.FeedKey, CloudPodcastID: cloudID}); err != nil {
		t.Fatal(err)
	}
	relative := "managed.audio"
	audioPath := s.downloads.Files().AbsolutePath(relative)
	if err := os.WriteFile(audioPath, []byte("downloaded audio"), 0600); err != nil {
		t.Fatal(err)
	}
	if err := s.store.Downloads().UpsertAsset(core.DownloadAssetSnapshot{
		FeedKey: sub.FeedKey, EpisodeKey: core.EpisodeKey{Raw: "episode"},
		Title: "Episode", EnclosureURL: "https://example.test/audio", IsValid: true, RelativePath: &relative,
	}); err != nil {
		t.Fatal(err)
	}
	db, err := sql.Open("sqlite", path)
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	if _, err := db.Exec(`CREATE TRIGGER reject_removal BEFORE DELETE ON feeds
		BEGIN SELECT RAISE(ABORT, 'simulated failed delete'); END;`); err != nil {
		t.Fatal(err)
	}
	if err := s.DeleteFeed(sub.FeedKey); err == nil {
		t.Fatal("expected transaction to fail")
	}
	if _, err := os.Stat(audioPath); err != nil {
		t.Fatalf("file missing after rollback: %v", err)
	}
	if pending, err := s.store.Sync().PendingTombstones(core.TombstoneSubscription, userID); err != nil || len(pending) != 0 {
		t.Fatalf("tombstones after rollback: %v, %v", pending, err)
	}
	if _, err := db.Exec("DROP TRIGGER reject_removal"); err != nil {
		t.Fatal(err)
	}
	if err := s.DeleteFeed(sub.FeedKey); err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(audioPath); !os.IsNotExist(err) {
		t.Fatalf("file remains after commit: %v", err)
	}
	if pending, err := s.store.Sync().PendingTombstones(core.TombstoneSubscription, userID); err != nil || len(pending) != 1 || pending[0] != cloudID {
		t.Fatalf("tombstones after commit: %v, %v", pending, err)
	}
}
