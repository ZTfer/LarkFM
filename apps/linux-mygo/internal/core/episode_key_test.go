package core

import (
	"testing"
	"time"
)

func TestResolveEpisodeKeyPriority(t *testing.T) {
	guid := "guid-ep-1"
	link := "https://example.com/show/ep1"
	enc := "https://cdn.example.com/ep1.mp3"
	title := "Episode One"
	pub := time.Date(2024, 1, 15, 12, 0, 0, 0, time.UTC)

	key := ResolveEpisodeKey(&guid, &link, &enc, &title, &pub)
	if key == nil || key.Source != IdentityGUID {
		t.Fatalf("%#v", key)
	}
	want := "8035d631b39c976dacbfe4df1f5cf9e4301de39a047e7cdd765f0aae82e6a99d"
	if key.Raw != want {
		t.Fatalf("got %s want %s", key.Raw, want)
	}

	key = ResolveEpisodeKey(nil, &link, &enc, &title, &pub)
	if key == nil || key.Source != IdentityLink {
		t.Fatalf("%#v", key)
	}

	key = ResolveEpisodeKey(nil, nil, nil, nil, nil)
	if key != nil {
		t.Fatal("expected nil")
	}
}

func TestEpisodeLinkNormalizesEquivalentSpellings(t *testing.T) {
	a := "https://EXAMPLE.test:443/%65pisode%2f1?q=%7e"
	b := "https://example.test/episode%2F1?q=~"
	left := ResolveEpisodeKey(nil, &a, nil, nil, nil)
	right := ResolveEpisodeKey(nil, &b, nil, nil, nil)
	if left == nil || right == nil || *left != *right {
		t.Fatalf("equivalent links produced different keys: %v and %v", left, right)
	}
}
