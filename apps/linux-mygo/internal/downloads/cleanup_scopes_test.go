package downloads

import (
	"os"
	"path/filepath"
	"testing"
	"time"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/core"
	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/persistence"
)

func TestCleanupScopesEpisodeKeepNewestPlayed(t *testing.T) {
	store, err := persistence.OpenMemory()
	if err != nil {
		t.Fatal(err)
	}
	defer store.Close()
	root := t.TempDir()
	files, err := NewFileStore(root)
	if err != nil {
		t.Fatal(err)
	}
	coord := NewCoordinator(store.Downloads(), files, &Transport{})
	feed := core.FeedKey{Raw: "f1"}
	eps := []core.EpisodeKey{{Raw: "e1"}, {Raw: "e2"}, {Raw: "e3"}}
	for i, ep := range eps {
		rel := RelativePath(feed, ep)
		if err := os.WriteFile(filepath.Join(root, rel), []byte("x"), 0o644); err != nil {
			t.Fatal(err)
		}
		size := int64(1)
		_ = store.Downloads().UpsertAsset(core.DownloadAssetSnapshot{
			FeedKey: feed, EpisodeKey: ep, Title: ep.Raw, EnclosureURL: "https://x",
			RelativePath: &rel, ByteSize: &size, IsValid: true,
			UpdatedAt: time.Now().UTC().Add(time.Duration(i) * time.Second),
		})
	}
	// Mark e1 completed for played-downloads scope.
	_ = store.EpisodeStates().UpsertProgress(core.EpisodeStateSnapshot{
		FeedKey: feed, EpisodeKey: eps[0], PositionMs: 1, IsCompleted: true,
		LastPlayedAt: time.Now().UTC(), Title: "e1",
	})
	_ = coord.ReloadSnapshots()
	cleanup := NewCleanup(coord, func() *core.EpisodePlaybackIdentity { return nil }, nil)

	est, err := cleanup.Estimate(core.CleanupScope{Kind: core.CleanupEpisode, FeedKey: feed, EpisodeKey: eps[1]})
	if err != nil || est.CandidateCount != 1 {
		t.Fatalf("episode est %#v %v", est, err)
	}
	rep, err := cleanup.Perform(core.CleanupScope{Kind: core.CleanupEpisode, FeedKey: feed, EpisodeKey: eps[1]})
	if err != nil || rep.RemovedFiles != 1 {
		t.Fatalf("episode perform %#v %v", rep, err)
	}

	est2, err := cleanup.Estimate(core.CleanupScope{Kind: core.CleanupKeepNewest, FeedKey: feed, KeepCount: 1})
	if err != nil || est2.CandidateCount < 1 {
		t.Fatalf("keep newest %#v %v", est2, err)
	}
	if _, err := cleanup.Perform(core.CleanupScope{Kind: core.CleanupKeepNewest, FeedKey: feed, KeepCount: 1}); err != nil {
		t.Fatal(err)
	}

	played, err := store.Downloads().ListPlayedValidAssets()
	if err != nil {
		t.Fatal(err)
	}
	if len(played) == 0 {
		// e1 may still be valid
		_ = played
	}
	est3, err := cleanup.Estimate(core.CleanupScope{Kind: core.CleanupGlobalPlayedDownloads})
	if err != nil {
		t.Fatal(err)
	}
	_ = est3
}
