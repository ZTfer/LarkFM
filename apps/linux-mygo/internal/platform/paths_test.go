package platform

import (
	"path/filepath"
	"runtime"
	"testing"
)

func TestLibraryDBPathUsesDataDir(t *testing.T) {
	path, err := LibraryDBPath()
	if err != nil {
		t.Fatal(err)
	}
	if filepath.Base(path) != "library.sqlite" {
		t.Fatalf("base %s", filepath.Base(path))
	}
	dir, err := DataDir()
	if err != nil {
		t.Fatal(err)
	}
	if filepath.Dir(path) != dir {
		t.Fatalf("dir %s want %s", filepath.Dir(path), dir)
	}
	if runtime.GOOS == "linux" || runtime.GOOS == "darwin" {
		if filepath.Base(dir) != "LarkFM" {
			t.Fatalf("data dir base %s", filepath.Base(dir))
		}
	}
}

func TestPlaybackCacheDir(t *testing.T) {
	path, err := PlaybackCacheDir()
	if err != nil {
		t.Fatal(err)
	}
	if filepath.Base(path) != "playback-cache" {
		t.Fatalf("base %s", filepath.Base(path))
	}
}

func TestAudioDir(t *testing.T) {
	path, err := AudioDir()
	if err != nil {
		t.Fatal(err)
	}
	if filepath.Base(path) != "audio" {
		t.Fatalf("base %s", filepath.Base(path))
	}
}
