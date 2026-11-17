package core

import "testing"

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
	if ep.CloudGUID() != "" {
		t.Fatalf("guid-source without column must not fall back to hash, got %q", ep.CloudGUID())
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
