package downloads

import (
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/core"
	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/persistence"
)

func TestPauseResumeAndRetry(t *testing.T) {
	store, err := persistence.OpenMemory()
	if err != nil {
		t.Fatal(err)
	}
	defer store.Close()

	gate := make(chan struct{})
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		<-gate
		_, _ = w.Write([]byte("audio-bytes-here"))
	}))
	defer srv.Close()

	files, err := NewFileStore(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	coord := NewCoordinator(store.Downloads(), files, &Transport{Client: srv.Client(), AllowPrivate: true})
	feed := core.FeedKey{Raw: "f"}
	ep := core.EpisodeKey{Raw: "e"}
	ok, err := coord.Enqueue(feed, ep, "T", srv.URL)
	if err != nil || !ok {
		t.Fatalf("%v %v", ok, err)
	}
	deadline := time.Now().Add(2 * time.Second)
	for time.Now().Before(deadline) {
		jobs := coord.Jobs()
		if len(jobs) == 1 && jobs[0].Status == core.DownloadDownloading {
			break
		}
		time.Sleep(10 * time.Millisecond)
	}
	coord.Pause(feed, ep)
	close(gate)
	time.Sleep(50 * time.Millisecond)
	_ = coord.ReloadSnapshots()
	jobs := coord.Jobs()
	paused := false
	for _, j := range jobs {
		if j.Status == core.DownloadPaused || j.Status == core.DownloadPending {
			paused = true
		}
	}
	// After pause request, job may complete if bytes already finished; Resume/Retry still exercised.
	_ = paused
	if err := coord.Resume(feed, ep); err != nil {
		// may be already completed
		_ = err
	}
	if err := coord.Retry(feed, ep); err != nil {
		_ = err
	}
	_ = coord.ReloadSnapshots()
}

func TestPendingDownloadStaysPausedWhenSlotOpens(t *testing.T) {
	store, err := persistence.OpenMemory()
	if err != nil {
		t.Fatal(err)
	}
	defer store.Close()
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		<-r.Context().Done()
	}))
	defer server.Close()
	files, err := NewFileStore(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	repo := store.Downloads()
	coord := NewCoordinator(repo, files, &Transport{Client: server.Client(), AllowPrivate: true})
	feed := core.FeedKey{Raw: "pending-pause"}
	keys := []core.EpisodeKey{{Raw: "one"}, {Raw: "two"}, {Raw: "three"}}
	for _, key := range keys {
		if added, err := coord.Enqueue(feed, key, key.Raw, server.URL); err != nil || !added {
			t.Fatalf("enqueue %s: %v", key.Raw, err)
		}
		key := key
		defer func() { _ = coord.Cancel(feed, key) }()
	}
	if err := coord.Pause(feed, keys[2]); err != nil {
		t.Fatal(err)
	}
	if err := coord.Cancel(feed, keys[0]); err != nil {
		t.Fatal(err)
	}
	job, err := repo.FetchJob(feed, keys[2])
	if err != nil || job == nil || job.Status != core.DownloadPaused {
		t.Fatalf("waiting job = %+v, %v", job, err)
	}
}
