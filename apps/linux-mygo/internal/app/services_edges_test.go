package app

import (
	"context"
	"net/http"
	"net/http/httptest"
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
	result := s.SyncNow()
	if result.Status != core.SyncSuccess {
		t.Fatalf("%#v", result)
	}
	deadline := time.Now().Add(2 * time.Second)
	for time.Now().Before(deadline) {
		if s.LastSyncResult().Status == core.SyncSuccess {
			break
		}
		time.Sleep(10 * time.Millisecond)
	}
	if s.LastSyncResult().Status != core.SyncSuccess {
		t.Fatalf("LastSyncResult %#v", s.LastSyncResult())
	}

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
