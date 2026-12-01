package app

import (
	"context"
	"net/http"
	"net/http/httptest"
	"path/filepath"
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
