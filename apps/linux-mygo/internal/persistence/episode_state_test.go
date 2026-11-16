package persistence

import (
	"path/filepath"
	"testing"
	"time"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/core"
)

func TestEpisodeStatePersistAndMostRecent(t *testing.T) {
	store, err := Open(filepath.Join(t.TempDir(), "library.sqlite"))
	if err != nil {
		t.Fatal(err)
	}
	defer store.Close()

	repo := store.EpisodeStates()
	enc := "https://cdn.example.com/a.mp3"
	older := core.EpisodeStateSnapshot{
		FeedKey:      core.FeedKey{Raw: "f1"},
		EpisodeKey:   core.EpisodeKey{Raw: "e1", Source: core.IdentityGUID},
		PositionMs:   1000,
		LastPlayedAt: time.Now().UTC().Add(-time.Hour),
		Title:        "Old",
		EnclosureURL: &enc,
	}
	newer := core.EpisodeStateSnapshot{
		FeedKey:      core.FeedKey{Raw: "f1"},
		EpisodeKey:   core.EpisodeKey{Raw: "e2", Source: core.IdentityGUID},
		PositionMs:   45000,
		LastPlayedAt: time.Now().UTC(),
		Title:        "New",
		EnclosureURL: &enc,
	}
	if err := repo.UpsertProgress(older); err != nil {
		t.Fatal(err)
	}
	if err := repo.UpsertProgress(newer); err != nil {
		t.Fatal(err)
	}
	got, err := repo.FetchMostRecentlyPlayed()
	if err != nil || got == nil {
		t.Fatalf("%v %#v", err, got)
	}
	if got.EpisodeKey.Raw != "e2" || got.PositionMs != 45000 {
		t.Fatalf("%#v", got)
	}
}
