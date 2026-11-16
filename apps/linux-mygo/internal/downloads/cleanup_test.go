package downloads

import (
	"os"
	"path/filepath"
	"testing"
	"time"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/core"
	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/persistence"
)

func TestCleanupProtectsCurrentPlayback(t *testing.T) {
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
	playing := core.EpisodeKey{Raw: "play"}
	other := core.EpisodeKey{Raw: "other"}
	for _, ep := range []core.EpisodeKey{playing, other} {
		rel := RelativePath(feed, ep)
		if err := os.WriteFile(filepath.Join(root, rel), []byte("audio"), 0o644); err != nil {
			t.Fatal(err)
		}
		size := int64(5)
		_ = store.Downloads().UpsertAsset(core.DownloadAssetSnapshot{
			FeedKey: feed, EpisodeKey: ep, Title: ep.Raw, EnclosureURL: "https://x",
			RelativePath: &rel, ByteSize: &size, IsValid: true, UpdatedAt: time.Now().UTC(),
		})
	}
	_ = coord.ReloadSnapshots()

	cur := &core.EpisodePlaybackIdentity{FeedKey: feed, EpisodeKey: playing}
	cleanup := NewCleanup(coord, func() *core.EpisodePlaybackIdentity { return cur }, nil)

	report, err := cleanup.Perform(core.CleanupScope{Kind: core.CleanupPodcast, FeedKey: feed})
	if err != nil {
		t.Fatal(err)
	}
	if report.RemovedFiles != 1 || report.SkippedProtected != 1 {
		t.Fatalf("report %#v", report)
	}
	still, _ := store.Downloads().FetchAsset(feed, playing)
	if still == nil || !still.IsValid {
		t.Fatal("playing asset removed")
	}
	gone, _ := store.Downloads().FetchAsset(feed, other)
	if gone != nil {
		t.Fatal("other asset should be gone")
	}
}
