package sync

import (
	"testing"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/core"
)

func TestRecordTombstoneIfMapped(t *testing.T) {
	eng, auth, store := newTestEngine(t, &MockRemote{})
	feed := core.FeedKey{Raw: "feed-1"}
	ep := core.EpisodeKey{Raw: "ep-1"}
	if err := store.UpsertEpisodeMap(core.CloudEpisodeMap{
		FeedKey: feed, EpisodeKey: ep, CloudEpisodeID: "cloud-ep", CloudPodcastID: "cloud-pod",
	}); err != nil {
		t.Fatal(err)
	}
	if err := store.UpsertPodcastMap(core.CloudPodcastMap{
		FeedKey: feed, CloudPodcastID: "cloud-pod", FeedURL: "https://x",
	}); err != nil {
		t.Fatal(err)
	}

	if err := eng.RecordTombstoneIfMapped(core.TombstoneFavorite, feed, ep); err != nil {
		t.Fatal(err)
	}
	pending, err := store.PendingTombstones(core.TombstoneFavorite, auth.Session().UserID)
	if err != nil || len(pending) != 1 || pending[0] != "cloud-ep" {
		t.Fatalf("%v %v", pending, err)
	}
	if err := eng.RecordTombstoneIfMapped(core.TombstoneSubscription, feed, ep); err != nil {
		t.Fatal(err)
	}
	subPending, err := store.PendingTombstones(core.TombstoneSubscription, auth.Session().UserID)
	if err != nil || len(subPending) != 1 {
		t.Fatalf("%v %v", subPending, err)
	}
	_ = eng.RecordTombstoneIfMapped("unknown", feed, ep)
}
