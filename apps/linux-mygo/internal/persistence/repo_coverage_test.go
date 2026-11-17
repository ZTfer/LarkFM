package persistence

import (
	"testing"
	"time"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/core"
)

func TestDownloadSettingsFavoritesQueueEpisodeStateCoverage(t *testing.T) {
	store, err := OpenMemory()
	if err != nil {
		t.Fatal(err)
	}
	defer store.Close()

	if err := store.Settings().Set("k", "v"); err != nil {
		t.Fatal(err)
	}
	got, ok, err := store.Settings().Get("k")
	if err != nil || !ok || got != "v" {
		t.Fatalf("%v %v %v", got, ok, err)
	}

	feed := core.FeedKey{Raw: "f1"}
	ep1 := core.EpisodeKey{Raw: "e1"}
	ep2 := core.EpisodeKey{Raw: "e2"}
	enc := "https://cdn.example.com/a.mp3"
	rel := "f1/e1.audio"
	size := int64(3)

	if err := store.Downloads().UpsertJob(core.DownloadJobSnapshot{
		FeedKey: feed, EpisodeKey: ep1, Title: "T", EnclosureURL: enc,
		Status: core.DownloadPending, Progress: 0, UpdatedAt: time.Now().UTC(),
	}); err != nil {
		t.Fatal(err)
	}
	jobs, err := store.Downloads().ListJobs()
	if err != nil || len(jobs) != 1 {
		t.Fatalf("%v %v", jobs, err)
	}
	job, err := store.Downloads().FetchJob(feed, ep1)
	if err != nil || job == nil {
		t.Fatal(err)
	}
	if err := store.Downloads().UpsertAsset(core.DownloadAssetSnapshot{
		FeedKey: feed, EpisodeKey: ep1, Title: "T", EnclosureURL: enc,
		RelativePath: &rel, ByteSize: &size, IsValid: true, UpdatedAt: time.Now().UTC(),
	}); err != nil {
		t.Fatal(err)
	}
	assets, err := store.Downloads().ListAssets()
	if err != nil || len(assets) != 1 {
		t.Fatal(err)
	}
	asset, err := store.Downloads().FetchAsset(feed, ep1)
	if err != nil || asset == nil {
		t.Fatal(err)
	}
	completed, err := store.Downloads().ListCompletedAssetsByFeed(feed)
	if err != nil || len(completed) != 1 {
		t.Fatal(err)
	}
	if err := store.Downloads().DeleteJob(feed, ep1); err != nil {
		t.Fatal(err)
	}
	if err := store.Downloads().DeleteAsset(feed, ep1); err != nil {
		t.Fatal(err)
	}
	_ = store.Downloads().UpsertAsset(core.DownloadAssetSnapshot{
		FeedKey: feed, EpisodeKey: ep2, Title: "T2", EnclosureURL: enc,
		RelativePath: &rel, ByteSize: &size, IsValid: true, UpdatedAt: time.Now().UTC(),
	})
	if err := store.Downloads().RemoveAllForFeed(feed); err != nil {
		t.Fatal(err)
	}

	if err := store.Favorites().AddFavorite(core.FavoriteSnapshot{
		FeedKey: feed, EpisodeKey: ep1, Title: "T", EnclosureURL: &enc,
	}); err != nil {
		t.Fatal(err)
	}
	okFav, err := store.Favorites().IsFavorite(feed, ep1)
	if err != nil || !okFav {
		t.Fatal(err)
	}
	if err := store.Favorites().RemoveFavorite(feed, ep1); err != nil {
		t.Fatal(err)
	}
	_ = store.Favorites().AddFavorite(core.FavoriteSnapshot{FeedKey: feed, EpisodeKey: ep1, Title: "T"})
	if err := store.Favorites().RemoveAllForFeed(feed); err != nil {
		t.Fatal(err)
	}

	a := core.QueueEntrySnapshot{FeedKey: feed, EpisodeKey: ep1, Title: "A", EnclosureURL: &enc}
	b := core.QueueEntrySnapshot{FeedKey: feed, EpisodeKey: ep2, Title: "B", EnclosureURL: &enc}
	if _, err := store.Queue().AddToEnd(a); err != nil {
		t.Fatal(err)
	}
	if _, err := store.Queue().AddToEnd(b); err != nil {
		t.Fatal(err)
	}
	front, err := store.Queue().PeekFront()
	if err != nil || front == nil || front.EpisodeKey.Raw != "e1" {
		t.Fatalf("%#v %v", front, err)
	}
	if err := store.Queue().Move(1, 0); err != nil {
		t.Fatal(err)
	}
	front, _ = store.Queue().PeekFront()
	if front == nil || front.EpisodeKey.Raw != "e2" {
		t.Fatalf("%#v", front)
	}
	if err := store.Queue().RemoveAllForFeed(feed); err != nil {
		t.Fatal(err)
	}

	if err := store.EpisodeStates().UpsertProgress(core.EpisodeStateSnapshot{
		FeedKey: feed, EpisodeKey: ep1, PositionMs: 10, Title: "T", LastPlayedAt: time.Now().UTC(),
	}); err != nil {
		t.Fatal(err)
	}
	if err := store.EpisodeStates().MarkCompleted(feed, ep1); err != nil {
		t.Fatal(err)
	}
	st, err := store.EpisodeStates().FetchState(feed, ep1)
	if err != nil || st == nil || !st.IsCompleted {
		t.Fatalf("%#v %v", st, err)
	}
	if err := store.EpisodeStates().MarkUnplayed(feed, ep1); err != nil {
		t.Fatal(err)
	}
	if err := store.History().UpsertHistory(core.ListeningHistorySnapshot{
		FeedKey: feed, EpisodeKey: ep1, Title: "T", LastListenedAt: time.Now().UTC(),
	}); err != nil {
		t.Fatal(err)
	}
	hist, err := store.History().ListHistory(10)
	if err != nil || len(hist) == 0 {
		t.Fatal(err)
	}
	if err := store.History().RemoveAllForFeed(feed); err != nil {
		t.Fatal(err)
	}
	if err := store.EpisodeStates().DeleteForFeed(feed); err != nil {
		t.Fatal(err)
	}
}
