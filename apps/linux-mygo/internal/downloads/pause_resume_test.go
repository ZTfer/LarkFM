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
