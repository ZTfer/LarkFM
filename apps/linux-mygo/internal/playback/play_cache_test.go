package playback

import (
	"bytes"
	"os"
	"path/filepath"
	"testing"
)

func TestPlayCacheStoreAndLookup(t *testing.T) {
	dir := t.TempDir()
	c := newPlayCache(dir)
	url := "https://cdn.example.com/ep.mp3"
	body := []byte("fake-audio-bytes")
	if err := c.Store(url, bytes.NewReader(body)); err != nil {
		t.Fatal(err)
	}
	f, ok := c.Lookup(url)
	if !ok {
		t.Fatal("lookup miss")
	}
	defer f.Close()
	got, err := os.ReadFile(f.Name())
	if err != nil {
		t.Fatal(err)
	}
	if !bytes.Equal(got, body) {
		t.Fatalf("got %q", got)
	}
	entries, _ := os.ReadDir(dir)
	if len(entries) != 1 {
		t.Fatalf("entries %d", len(entries))
	}
	if filepath.Ext(entries[0].Name()) != ".bin" {
		t.Fatalf("name %s", entries[0].Name())
	}
}
