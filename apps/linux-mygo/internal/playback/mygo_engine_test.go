package playback

import (
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"testing"
	"time"
)

func TestMyGoEngineLifecycleWithoutValidAudio(t *testing.T) {
	eng := NewMyGoEngine()
	defer func() { _ = eng.Close() }()

	eng.SetCacheDir(t.TempDir())
	eng.SetCacheDir("") // clear
	eng.SetCacheDir(t.TempDir())
	eng.SetOnEnd(func() {})
	eng.SetRate(1.5)

	if eng.Playing() {
		t.Fatal("idle should not play")
	}
	if eng.PositionMs() != 0 || eng.DurationMs() != 0 {
		t.Fatal("idle position")
	}
	if eng.Buffering() {
		t.Fatal("idle buffering")
	}
	if eng.BufferedFraction() != 1 {
		t.Fatalf("idle buffered %v", eng.BufferedFraction())
	}

	missing := filepath.Join(t.TempDir(), "missing.mp3")
	if err := eng.Load(missing); err == nil {
		t.Fatal("expected missing file error")
	}

	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		_, _ = w.Write([]byte("not-really-audio"))
	}))
	defer srv.Close()
	eng.client = srv.Client()
	eng.allowPrivate = true

	eng.Warm(srv.URL + "/a.mp3")
	eng.Warm(srv.URL + "/a.mp3") // dedup
	deadline := time.Now().Add(2 * time.Second)
	for time.Now().Before(deadline) {
		eng.mu.Lock()
		ready := eng.warmSrc != nil || eng.warmURL != ""
		eng.mu.Unlock()
		if ready {
			break
		}
		time.Sleep(10 * time.Millisecond)
	}
	eng.DropWarm()
	eng.Warm("")            // no-op
	eng.Warm("/local/path") // non-http no-op

	// Load HTTP may fail at OpenStream for invalid codec; still exercises path.
	_ = eng.Load(srv.URL + "/a.mp3")
	_ = eng.Pause()
	_ = eng.Play()
	_ = eng.SeekMs(0)
	_ = eng.Close()
}
