package downloads

import (
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"testing"
	"time"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/core"
	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/persistence"
)

func TestEnqueueDedupAndComplete(t *testing.T) {
	store, err := persistence.OpenMemory()
	if err != nil {
		t.Fatal(err)
	}
	defer store.Close()

	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Length", "4")
		_, _ = w.Write([]byte("abcd"))
	}))
	defer srv.Close()

	files, err := NewFileStore(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	coord := NewCoordinator(store.Downloads(), files, &Transport{Client: srv.Client(), AllowPrivate: true})

	feed := core.FeedKey{Raw: "f1"}
	ep := core.EpisodeKey{Raw: "e1"}
	ok, err := coord.Enqueue(feed, ep, "T", srv.URL)
	if err != nil || !ok {
		t.Fatalf("enqueue %v %v", ok, err)
	}
	ok2, err := coord.Enqueue(feed, ep, "T", srv.URL)
	if err != nil || ok2 {
		t.Fatalf("dedup want false got %v err %v", ok2, err)
	}

	deadline := time.Now().Add(3 * time.Second)
	for time.Now().Before(deadline) {
		assets := coord.Assets()
		if len(assets) == 1 && assets[0].IsValid {
			break
		}
		time.Sleep(20 * time.Millisecond)
		_ = coord.ReloadSnapshots()
	}
	assets := coord.Assets()
	if len(assets) != 1 || !assets[0].IsValid || assets[0].RelativePath == nil {
		t.Fatalf("assets %#v", assets)
	}
	if !files.FileExists(*assets[0].RelativePath) {
		t.Fatal("file missing")
	}
	jobs := coord.Jobs()
	if len(jobs) != 0 {
		t.Fatalf("job should be cleared %#v", jobs)
	}
}

func TestCancelRemovesPartial(t *testing.T) {
	store, err := persistence.OpenMemory()
	if err != nil {
		t.Fatal(err)
	}
	defer store.Close()

	block := make(chan struct{})
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		<-block
		_, _ = w.Write([]byte("data"))
	}))
	defer srv.Close()
	defer close(block)

	files, err := NewFileStore(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	coord := NewCoordinator(store.Downloads(), files, &Transport{Client: srv.Client(), AllowPrivate: true})
	feed := core.FeedKey{Raw: "f1"}
	ep := core.EpisodeKey{Raw: "e1"}
	if _, err := coord.Enqueue(feed, ep, "T", srv.URL); err != nil {
		t.Fatal(err)
	}
	time.Sleep(50 * time.Millisecond)
	if err := coord.Cancel(feed, ep); err != nil {
		t.Fatal(err)
	}
	deadline := time.Now().Add(2 * time.Second)
	for time.Now().Before(deadline) {
		_ = coord.ReloadSnapshots()
		if len(coord.Jobs()) == 0 {
			break
		}
		time.Sleep(20 * time.Millisecond)
	}
	if len(coord.Jobs()) != 0 {
		t.Fatalf("jobs leftover %#v", coord.Jobs())
	}
	tmp := files.TemporaryPath(feed, ep)
	if _, err := os.Stat(tmp); !os.IsNotExist(err) {
		t.Fatalf("partial still present: %v", err)
	}
}

func TestReconcileMarksMissingInvalid(t *testing.T) {
	store, err := persistence.OpenMemory()
	if err != nil {
		t.Fatal(err)
	}
	defer store.Close()
	root := t.TempDir()
	files, err := NewFileStore(root)
	if err != nil {
		t.Fatal(err)
	}
	feed := core.FeedKey{Raw: "f1"}
	ep := core.EpisodeKey{Raw: "e1"}
	rel := RelativePath(feed, ep)
	path := filepath.Join(root, rel)
	if err := os.WriteFile(path, []byte("x"), 0o644); err != nil {
		t.Fatal(err)
	}
	size := int64(1)
	_ = store.Downloads().UpsertAsset(core.DownloadAssetSnapshot{
		FeedKey: feed, EpisodeKey: ep, Title: "T", EnclosureURL: "https://x",
		RelativePath: &rel, ByteSize: &size, IsValid: true, UpdatedAt: time.Now().UTC(),
	})
	_ = os.Remove(path)

	coord := NewCoordinator(store.Downloads(), files, &Transport{})
	if err := coord.ReconcileOnLaunch(); err != nil {
		t.Fatal(err)
	}
	asset, err := store.Downloads().FetchAsset(feed, ep)
	if err != nil || asset == nil || asset.IsValid {
		t.Fatalf("want invalid asset %#v err %v", asset, err)
	}
}

func TestApplyAutoDownloadRespectsLimitAndPubDate(t *testing.T) {
	store, err := persistence.OpenMemory()
	if err != nil {
		t.Fatal(err)
	}
	defer store.Close()
	files, err := NewFileStore(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	coord := NewCoordinator(store.Downloads(), files, &Transport{
		Client: &http.Client{Transport: roundTripFunc(func(*http.Request) (*http.Response, error) {
			return &http.Response{StatusCode: 500, Body: http.NoBody}, nil
		})},
	})

	old := time.Date(2020, 1, 1, 0, 0, 0, 0, time.UTC)
	newer := time.Date(2024, 1, 1, 0, 0, 0, 0, time.UTC)
	enc := "https://example.com/a.mp3"
	feed := core.FeedKey{Raw: "f1"}
	newly := []core.EpisodeSnapshot{
		{FeedKey: feed, EpisodeKey: core.EpisodeKey{Raw: "no-date"}, Title: "A", EnclosureURL: &enc},
		{FeedKey: feed, EpisodeKey: core.EpisodeKey{Raw: "old"}, Title: "B", EnclosureURL: &enc, PubDate: &old},
		{FeedKey: feed, EpisodeKey: core.EpisodeKey{Raw: "new"}, Title: "C", EnclosureURL: &enc, PubDate: &newer},
	}
	sub := core.SubscriptionSnapshot{
		FeedKey:             feed,
		AutoDownloadEnabled: true,
		AutoDownloadLimit:   core.AutoDownloadOne,
	}
	coord.ApplyAutoDownload(sub, newly)
	_ = coord.ReloadSnapshots()
	jobs := coord.Jobs()
	if len(jobs) != 1 || jobs[0].EpisodeKey.Raw != "new" {
		t.Fatalf("jobs %#v", jobs)
	}
}

type roundTripFunc func(*http.Request) (*http.Response, error)

func (f roundTripFunc) RoundTrip(r *http.Request) (*http.Response, error) { return f(r) }
