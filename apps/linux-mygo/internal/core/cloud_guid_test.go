package core

import (
	"encoding/json"
	"os"
	"path/filepath"
	"testing"
)

func TestEpisodeSnapshotCloudGUID(t *testing.T) {
	guid := "rss-1"
	link := "https://example.com/ep"
	enc := "https://cdn.example.com/a.mp3"
	ep := EpisodeSnapshot{
		EpisodeKey:   EpisodeKey{Raw: "hashed", Source: IdentityGUID},
		GUID:         &guid,
		Link:         &link,
		EnclosureURL: &enc,
	}
	if ep.CloudGUID() != guid {
		t.Fatalf("got %q", ep.CloudGUID())
	}
	ep.GUID = nil
	if ep.CloudGUID() != link {
		t.Fatalf("guid-source without a stored GUID should use the link, got %q", ep.CloudGUID())
	}
	ep.EpisodeKey.Source = IdentityLink
	if ep.CloudGUID() != link {
		t.Fatalf("link fallback %q", ep.CloudGUID())
	}
	ep.Link = nil
	ep.EpisodeKey.Source = IdentityEnclosure
	if ep.CloudGUID() != enc {
		t.Fatalf("enclosure fallback %q", ep.CloudGUID())
	}
}

func TestEpisodeSnapshotCloudGUIDContract(t *testing.T) {
	path := filepath.Join(repoRoot(t), "packages", "contracts", "sync", "native-v1", "cases", "episode-cloud-guid", "expected.json")
	data, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	var vectors struct {
		Cases []struct {
			Guid      *string
			Link      *string
			Enclosure *string
			Expected  *string
		}
	}
	if err := json.Unmarshal(data, &vectors); err != nil {
		t.Fatal(err)
	}
	for _, vector := range vectors.Cases {
		ep := EpisodeSnapshot{GUID: vector.Guid, Link: vector.Link, EnclosureURL: vector.Enclosure}
		expected := ""
		if vector.Expected != nil {
			expected = *vector.Expected
		}
		if got := ep.CloudGUID(); got != expected {
			t.Errorf("cloud GUID = %q, want %q", got, expected)
		}
	}
}
