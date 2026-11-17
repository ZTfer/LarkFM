package persistence

import (
	"testing"
	"time"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/core"
)

func TestListPlayedValidAssets(t *testing.T) {
	store, err := OpenMemory()
	if err != nil {
		t.Fatal(err)
	}
	defer store.Close()
	feed := core.FeedKey{Raw: "f"}
	ep := core.EpisodeKey{Raw: "e"}
	rel := "f/e.audio"
	size := int64(9)
	if err := store.Downloads().UpsertAsset(core.DownloadAssetSnapshot{
		FeedKey: feed, EpisodeKey: ep, Title: "T", EnclosureURL: "https://x",
		RelativePath: &rel, ByteSize: &size, IsValid: true, UpdatedAt: time.Now().UTC(),
	}); err != nil {
		t.Fatal(err)
	}
	if err := store.EpisodeStates().UpsertProgress(core.EpisodeStateSnapshot{
		FeedKey: feed, EpisodeKey: ep, PositionMs: 1, IsCompleted: true,
		LastPlayedAt: time.Now().UTC(), Title: "T",
	}); err != nil {
		t.Fatal(err)
	}
	list, err := store.Downloads().ListPlayedValidAssets()
	if err != nil || len(list) != 1 {
		t.Fatalf("%v %v", list, err)
	}
}
