package persistence

import (
	"path/filepath"
	"testing"
	"time"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/core"
)

func TestUpsertProgressLastWriteWinsByTimestamp(t *testing.T) {
	store, err := Open(filepath.Join(t.TempDir(), "library.sqlite"))
	if err != nil {
		t.Fatal(err)
	}
	defer store.Close()

	repo := store.EpisodeStates()
	feed := core.FeedKey{Raw: "f"}
	ep := core.EpisodeKey{Raw: "e", Source: core.IdentityGUID}
	newer := time.Date(2026, 11, 17, 12, 0, 0, 0, time.UTC)
	older := newer.Add(-time.Hour)

	if err := repo.UpsertProgress(core.EpisodeStateSnapshot{
		FeedKey: feed, EpisodeKey: ep, PositionMs: 5000, LastPlayedAt: newer, Title: "T",
	}); err != nil {
		t.Fatal(err)
	}
	if err := repo.UpsertProgress(core.EpisodeStateSnapshot{
		FeedKey: feed, EpisodeKey: ep, PositionMs: 1, LastPlayedAt: older, Title: "T",
	}); err != nil {
		t.Fatal(err)
	}
	got, err := repo.FetchState(feed, ep)
	if err != nil || got == nil || got.PositionMs != 5000 {
		t.Fatalf("older cloud write must not overwrite: %#v %v", got, err)
	}
}
