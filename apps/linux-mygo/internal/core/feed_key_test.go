package core

import (
	"encoding/json"
	"os"
	"path/filepath"
	"runtime"
	"testing"
)

func TestCanonicalFeedURLBasics(t *testing.T) {
	got, err := CanonicalFeedURL("  Example.COM/feed#frag  ")
	if err != nil {
		t.Fatal(err)
	}
	if got != "https://example.com/feed" {
		t.Fatalf("got %q", got)
	}

	if _, err := CanonicalFeedURL("ftp://example.com/a"); err == nil {
		t.Fatal("expected unsupported-scheme")
	} else if ce, ok := err.(*ContractError); !ok || ce.Code != "unsupported-scheme" {
		t.Fatalf("got %#v", err)
	}

	if _, err := CanonicalFeedURL("   "); err == nil {
		t.Fatal("expected empty-url")
	}
}

func TestFeedKeyVectors(t *testing.T) {
	path := filepath.Join(repoRoot(t), "packages", "contracts", "feeds", "native-v1", "vectors", "feed-key.json")
	data, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	var doc struct {
		Cases []struct {
			ID         string `json:"id"`
			Input      string `json:"input"`
			Normalized string `json:"normalized"`
			FeedKey    string `json:"feedKey"`
		} `json:"cases"`
	}
	if err := json.Unmarshal(data, &doc); err != nil {
		t.Fatal(err)
	}
	for _, c := range doc.Cases {
		normalized, err := CanonicalFeedURL(c.Input)
		if err != nil {
			t.Fatalf("%s: %v", c.ID, err)
		}
		if normalized != c.Normalized {
			t.Fatalf("%s: normalized %q want %q", c.ID, normalized, c.Normalized)
		}
		key := FeedKeyFromCanonical(normalized)
		if key.Raw != c.FeedKey {
			t.Fatalf("%s: feedKey %q want %q", c.ID, key.Raw, c.FeedKey)
		}
	}
}

func repoRoot(t *testing.T) string {
	t.Helper()
	_, file, _, ok := runtime.Caller(0)
	if !ok {
		t.Fatal("runtime.Caller failed")
	}
	// apps/linux-mygo/internal/core -> repo root
	return filepath.Clean(filepath.Join(filepath.Dir(file), "..", "..", "..", ".."))
}
