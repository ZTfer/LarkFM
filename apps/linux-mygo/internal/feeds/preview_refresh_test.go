package feeds

import (
	"context"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/core"
	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/persistence"
)

func TestPreviewZeroWriteAndAlreadySubscribed(t *testing.T) {
	store, err := persistence.OpenMemory()
	if err != nil {
		t.Fatal(err)
	}
	defer store.Close()

	xml := mustReadFixture(t, "feed-basic-rss20")
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		_, _ = w.Write(xml)
	}))
	defer srv.Close()

	fetcher := NewFetcher()
	fetcher.AllowPrivate = true
	fetcher.Client = srv.Client()
	preview := &PreviewService{Fetcher: fetcher, Repo: store.Subscriptions()}

	ctx := context.Background()
	first, err := preview.Preview(ctx, srv.URL+"/show.xml")
	if err != nil {
		t.Fatal(err)
	}
	if first.AlreadySubscribed {
		t.Fatal("should not be subscribed yet")
	}
	list, err := store.Subscriptions().ListSubscriptions(true)
	if err != nil || len(list) != 0 {
		t.Fatalf("preview wrote library: %v %v", list, err)
	}

	if _, err := store.Subscriptions().ConfirmSubscribe(first.CanonicalURL, first.Parsed, false, core.AutoDownloadOne); err != nil {
		t.Fatal(err)
	}
	second, err := preview.Preview(ctx, srv.URL+"/show.xml")
	if err != nil {
		t.Fatal(err)
	}
	if !second.AlreadySubscribed {
		t.Fatal("expected AlreadySubscribed")
	}
}

func TestRefreshOneSharesInflightAndMarksFailure(t *testing.T) {
	store, err := persistence.OpenMemory()
	if err != nil {
		t.Fatal(err)
	}
	defer store.Close()

	xml := mustReadFixture(t, "feed-basic-rss20")
	parsed, err := ParseRSS(xml, time.Now().UTC())
	if err != nil {
		t.Fatal(err)
	}

	var hits atomic.Int32
	var release sync.WaitGroup
	release.Add(1)
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		hits.Add(1)
		release.Wait()
		_, _ = w.Write(xml)
	}))
	defer srv.Close()

	snap, err := store.Subscriptions().ConfirmSubscribe(srv.URL+"/feed.xml", parsed, false, core.AutoDownloadOne)
	if err != nil {
		t.Fatal(err)
	}

	fetcher := NewFetcher()
	fetcher.AllowPrivate = true
	fetcher.Client = srv.Client()
	coord := NewRefreshCoordinator(store.Subscriptions(), fetcher)

	ctx := context.Background()
	var wg sync.WaitGroup
	errs := make(chan error, 2)
	for i := 0; i < 2; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			_, err := coord.RefreshOne(ctx, snap.FeedKey)
			errs <- err
		}()
	}
	time.Sleep(50 * time.Millisecond)
	release.Done()
	wg.Wait()
	close(errs)
	for err := range errs {
		if err != nil {
			t.Fatal(err)
		}
	}
	if hits.Load() != 1 {
		t.Fatalf("inflight not shared: hits=%d", hits.Load())
	}

	failSrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		http.Error(w, "boom", http.StatusInternalServerError)
	}))
	defer failSrv.Close()

	// Point subscription at failing URL via refresh apply of same key after upsert URL change:
	// MarkRefreshFailure path: swap fetcher to fail against current URL by using a new coordinator
	// against a feed that returns HTTP 500 — update by confirming a distinct URL then refreshing.
	parsedFail := parsed
	failSnap, err := store.Subscriptions().ConfirmSubscribe(failSrv.URL+"/bad.xml", parsedFail, false, core.AutoDownloadOne)
	if err != nil {
		t.Fatal(err)
	}
	failFetcher := NewFetcher()
	failFetcher.AllowPrivate = true
	failFetcher.Client = failSrv.Client()
	failCoord := NewRefreshCoordinator(store.Subscriptions(), failFetcher)
	if _, err := failCoord.RefreshOne(ctx, failSnap.FeedKey); err == nil {
		t.Fatal("expected refresh failure")
	}
	sub, err := store.Subscriptions().FetchSubscription(failSnap.FeedKey)
	if err != nil || sub == nil {
		t.Fatalf("sub %v %v", sub, err)
	}
	if sub.LastRefreshError == nil || *sub.LastRefreshError == "" {
		t.Fatalf("expected LastRefreshError marked, got %#v", sub)
	}
}

func TestRefreshAllPartialFailure(t *testing.T) {
	store, err := persistence.OpenMemory()
	if err != nil {
		t.Fatal(err)
	}
	defer store.Close()

	xml := mustReadFixture(t, "feed-basic-rss20")
	parsed, err := ParseRSS(xml, time.Now().UTC())
	if err != nil {
		t.Fatal(err)
	}

	okSrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		_, _ = w.Write(xml)
	}))
	defer okSrv.Close()
	badSrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		http.Error(w, "nope", 500)
	}))
	defer badSrv.Close()

	if _, err := store.Subscriptions().ConfirmSubscribe(okSrv.URL+"/a.xml", parsed, false, core.AutoDownloadOne); err != nil {
		t.Fatal(err)
	}
	if _, err := store.Subscriptions().ConfirmSubscribe(badSrv.URL+"/b.xml", parsed, false, core.AutoDownloadOne); err != nil {
		t.Fatal(err)
	}

	// Single fetcher client works for both servers (httptest).
	fetcher := NewFetcher()
	fetcher.AllowPrivate = true
	fetcher.Client = http.DefaultClient
	coord := NewRefreshCoordinator(store.Subscriptions(), fetcher)
	ok, fail := coord.RefreshAll(context.Background())
	if ok < 1 || fail < 1 {
		t.Fatalf("ok=%d fail=%d", ok, fail)
	}
}

func mustReadFixture(t *testing.T, id string) []byte {
	t.Helper()
	data, err := os.ReadFile(filepath.Join(fixtureDir(t, id), "input.xml"))
	if err != nil {
		t.Fatal(err)
	}
	return data
}
