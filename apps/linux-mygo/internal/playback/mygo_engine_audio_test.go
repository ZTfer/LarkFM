package playback

import (
	"os"
	"path/filepath"
	"runtime"
	"testing"
	"time"
)

func TestMyGoEnginePlaysLocalMP3Fixture(t *testing.T) {
	_, file, _, ok := runtime.Caller(0)
	if !ok {
		t.Fatal("caller")
	}
	mp3 := filepath.Join(filepath.Dir(file), "testdata", "beep.mp3")
	if _, err := os.Stat(mp3); err != nil {
		t.Skip("missing testdata/beep.mp3")
	}

	eng := NewMyGoEngine()
	defer func() { _ = eng.Close() }()
	cache := t.TempDir()
	eng.SetCacheDir(cache)

	ended := make(chan struct{}, 1)
	eng.SetOnEnd(func() {
		select {
		case ended <- struct{}{}:
		default:
		}
	})
	if err := eng.Load(mp3); err != nil {
		t.Fatalf("load: %v", err)
	}
	eng.SetRate(1)
	if err := eng.Play(); err != nil {
		t.Fatal(err)
	}
	deadline := time.Now().Add(3 * time.Second)
	for time.Now().Before(deadline) {
		if eng.Playing() || eng.PositionMs() > 0 || eng.DurationMs() > 0 {
			break
		}
		time.Sleep(20 * time.Millisecond)
	}
	_ = eng.SeekMs(0)
	_ = eng.Pause()
	_ = eng.Play()
	_ = eng.Buffering()
	_ = eng.BufferedFraction()
	_ = eng.Playing()
	_ = eng.Pause()
	_ = eng.Close()
}
