package feeds

import (
	"encoding/json"
	"os"
	"path/filepath"
	"runtime"
	"testing"
	"time"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/core"
)

func TestParseBasicRSS20Fixture(t *testing.T) {
	dir := fixtureDir(t, "feed-basic-rss20")
	data, err := os.ReadFile(filepath.Join(dir, "input.xml"))
	if err != nil {
		t.Fatal(err)
	}
	parsed, err := ParseRSS(data, time.Unix(0, 0).UTC())
	if err != nil {
		t.Fatal(err)
	}
	expected := readExpected(t, dir)
	if parsed.Title != expected.Title {
		t.Fatalf("title %q want %q", parsed.Title, expected.Title)
	}
	if len(parsed.Episodes) != len(expected.Episodes) {
		t.Fatalf("episodes %d want %d", len(parsed.Episodes), len(expected.Episodes))
	}
	for i, ep := range parsed.Episodes {
		want := expected.Episodes[i]
		if ep.EpisodeKey.Raw != want.EpisodeKey {
			t.Fatalf("ep[%d] key %s want %s", i, ep.EpisodeKey.Raw, want.EpisodeKey)
		}
		if string(ep.EpisodeKey.Source) != want.IdentitySource {
			t.Fatalf("ep[%d] source %s want %s", i, ep.EpisodeKey.Source, want.IdentitySource)
		}
		if ep.Title != want.Title {
			t.Fatalf("ep[%d] title %q want %q", i, ep.Title, want.Title)
		}
	}
	if parsed.SkippedCount != expected.SkippedCount {
		t.Fatalf("skipped %d", parsed.SkippedCount)
	}
}

func TestParseErrorFixtures(t *testing.T) {
	cases := []struct {
		id   string
		code string
	}{
		{"error-html", "unsupported-feed"},
		{"error-atom", "unsupported-feed"},
		{"error-malformed-xml", "malformed-xml"},
	}
	for _, c := range cases {
		t.Run(c.id, func(t *testing.T) {
			dir := fixtureDir(t, c.id)
			entries, _ := os.ReadDir(dir)
			var input string
			for _, e := range entries {
				switch filepath.Ext(e.Name()) {
				case ".xml", ".html":
					if e.Name() != "meta.json" {
						input = filepath.Join(dir, e.Name())
					}
				}
			}
			if input == "" {
				t.Fatal("no input")
			}
			data, err := os.ReadFile(input)
			if err != nil {
				t.Fatal(err)
			}
			_, err = ParseRSS(data, time.Now().UTC())
			ce, ok := err.(*core.ContractError)
			if !ok || ce.Code != c.code {
				t.Fatalf("got %#v want %s", err, c.code)
			}
		})
	}
}

func TestParseUnidentifiableSkipped(t *testing.T) {
	dir := fixtureDir(t, "feed-unidentifiable-item")
	data, err := os.ReadFile(filepath.Join(dir, "input.xml"))
	if err != nil {
		t.Fatal(err)
	}
	parsed, err := ParseRSS(data, time.Now().UTC())
	if err != nil {
		t.Fatal(err)
	}
	expected := readExpected(t, dir)
	if parsed.SkippedCount != expected.SkippedCount {
		t.Fatalf("skipped %d want %d", parsed.SkippedCount, expected.SkippedCount)
	}
}

type expectedFeed struct {
	Title        string `json:"title"`
	SkippedCount int    `json:"skippedCount"`
	Episodes     []struct {
		Title          string `json:"title"`
		EpisodeKey     string `json:"episodeKey"`
		IdentitySource string `json:"identitySource"`
	} `json:"episodes"`
}

func readExpected(t *testing.T, dir string) expectedFeed {
	t.Helper()
	data, err := os.ReadFile(filepath.Join(dir, "expected.json"))
	if err != nil {
		t.Fatal(err)
	}
	var expected expectedFeed
	if err := json.Unmarshal(data, &expected); err != nil {
		t.Fatal(err)
	}
	return expected
}

func fixtureDir(t *testing.T, id string) string {
	t.Helper()
	_, file, _, ok := runtime.Caller(0)
	if !ok {
		t.Fatal("caller")
	}
	root := filepath.Clean(filepath.Join(filepath.Dir(file), "..", "..", "..", ".."))
	return filepath.Join(root, "packages", "contracts", "feeds", "native-v1", "fixtures", id)
}
