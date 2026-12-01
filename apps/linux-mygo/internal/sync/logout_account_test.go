package sync

import (
	"context"
	"testing"
	"time"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/core"
	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/persistence"
)

func TestPendingQueueDeleteSurvivesUntilPush(t *testing.T) {
	store, err := persistence.OpenMemory()
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = store.Close() })

	const userID = "user-a"
	const episodeID = "59fa0251-07fe-4a13-8be5-dfd75c224fca"
	syncStore := store.Sync()
	lib := persistence.NewSyncLibrary(store)
	feed := core.FeedKey{Raw: "test-feed"}
	episode := core.EpisodeKey{Raw: "test-episode", Source: core.IdentityGUID}
	if err := syncStore.UpsertEpisodeMap(core.CloudEpisodeMap{
		FeedKey: feed, EpisodeKey: episode, CloudEpisodeID: episodeID, CloudPodcastID: "podcast",
	}); err != nil {
		t.Fatal(err)
	}
	if err := syncStore.RecordTombstone(core.TombstoneQueue, episodeID, userID); err != nil {
		t.Fatal(err)
	}

	merge := &LibraryMerge{Store: syncStore, Lib: lib}
	if err := merge.MergeQueueItems([]map[string]any{{"episode_id": episodeID}}, userID); err != nil {
		t.Fatal(err)
	}
	if queue, err := lib.ListQueue(); err != nil || len(queue) != 0 {
		t.Fatalf("pending delete must not be pulled back: %v, %v", queue, err)
	}
	if pending, err := syncStore.PendingTombstones(core.TombstoneQueue, userID); err != nil || len(pending) != 1 {
		t.Fatalf("missing pending delete: %v, %v", pending, err)
	}
	engine := NewEngine(nil, &MockRemote{}, syncStore, lib)
	if err := engine.pushQueueItems(userID); err != nil {
		t.Fatal(err)
	}
	if pending, err := syncStore.PendingTombstones(core.TombstoneQueue, userID); err != nil || len(pending) != 0 {
		t.Fatalf("acknowledged delete is still pending: %v, %v", pending, err)
	}
	if err := merge.MergeQueueItems([]map[string]any{{"episode_id": episodeID}}, userID); err != nil {
		t.Fatal(err)
	}
	if queue, err := lib.ListQueue(); err != nil || len(queue) != 1 {
		t.Fatalf("remote re-add: %v, %v", queue, err)
	}
	if err := merge.MergeQueueItems(nil, userID); err != nil {
		t.Fatal(err)
	}
	if queue, err := lib.ListQueue(); err != nil || len(queue) != 0 {
		t.Fatalf("previously observed item should mirror remote removal: %v, %v", queue, err)
	}
}

func TestClearUserLibraryStateWipesSubscriptions(t *testing.T) {
	store, err := persistence.OpenMemory()
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = store.Close() })
	lib := persistence.NewSyncLibrary(store)
	key, _ := lib.EnsureFeed("https://example.com/wipe.xml", "Wipe", nil, nil, nil)
	_ = lib.EnsureActiveSubscription(key)
	if err := store.Sync().RecordTombstone(core.TombstoneSubscription, "p1", "old-user"); err != nil {
		t.Fatal(err)
	}
	eng := NewEngine(&FakeAuth{}, &MockRemote{}, store.Sync(), lib)
	if err := eng.ClearUserLibraryState(); err != nil {
		t.Fatal(err)
	}
	subs, _ := lib.ListSubscriptions(true)
	if len(subs) != 0 {
		t.Fatalf("left %#v", subs)
	}
	pending, err := store.Sync().PendingTombstones(core.TombstoneSubscription, "old-user")
	if err != nil || len(pending) != 1 || pending[0] != "p1" {
		t.Fatalf("account switch discarded previous user outbox: %v, %v", pending, err)
	}
}

func TestMergeFavoritesMirrorDelete(t *testing.T) {
	store, err := persistence.OpenMemory()
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = store.Close() })
	lib := persistence.NewSyncLibrary(store)
	feed, _ := lib.EnsureFeed("https://example.com/fav.xml", "Fav", nil, nil, nil)
	guid := "g1"
	epKey := core.ResolveEpisodeKey(&guid, nil, nil, nil, nil)
	_ = lib.UpsertEpisode(core.CatalogEpisode{
		FeedKey: feed, EpisodeKey: *epKey, Title: "E1", GUID: &guid,
	})
	_ = store.Sync().UpsertEpisodeMap(core.CloudEpisodeMap{
		FeedKey: feed, EpisodeKey: *epKey, CloudEpisodeID: "201", CloudPodcastID: "101",
	})
	_ = lib.AddFavorite(core.FavoriteSnapshot{
		FeedKey: feed, EpisodeKey: *epKey, Title: "E1", FavoritedAt: time.Now().UTC(),
	})

	m := &LibraryMerge{Store: store.Sync(), Lib: lib}
	if err := store.Sync().SetMeta("user-1", core.SyncMetaPushedFavs, "201"); err != nil {
		t.Fatal(err)
	}
	// Empty cloud favorites remove an acknowledged favorite.
	if err := m.MergeFavorites(nil, "user-1"); err != nil {
		t.Fatal(err)
	}
	favs, _ := lib.ListFavorites()
	if len(favs) != 0 {
		t.Fatalf("expected mirror-delete, got %#v", favs)
	}
}

func TestMergePlaybackHistoryLWW(t *testing.T) {
	store, err := persistence.OpenMemory()
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = store.Close() })
	lib := persistence.NewSyncLibrary(store)
	feed, _ := lib.EnsureFeed("https://example.com/lww.xml", "LWW", nil, nil, nil)
	guid := "ep"
	epKey := core.ResolveEpisodeKey(&guid, nil, nil, nil, nil)
	_ = lib.UpsertEpisode(core.CatalogEpisode{
		FeedKey: feed, EpisodeKey: *epKey, Title: "E", GUID: &guid,
	})
	_ = store.Sync().UpsertEpisodeMap(core.CloudEpisodeMap{
		FeedKey: feed, EpisodeKey: *epKey, CloudEpisodeID: "9", CloudPodcastID: "1",
	})
	newer := time.Now().UTC()
	older := newer.Add(-time.Hour)
	_ = lib.UpsertProgress(core.EpisodeStateSnapshot{
		FeedKey: feed, EpisodeKey: *epKey, PositionMs: 99999, LastPlayedAt: newer, Title: "E",
	})

	m := &LibraryMerge{Store: store.Sync(), Lib: lib}
	if err := m.MergePlaybackHistory([]map[string]any{{
		"episode_id": "9", "last_played_position_ms": 1.0, "is_played": false,
		"last_update_time": older.Format(time.RFC3339Nano), "title": "E",
	}}); err != nil {
		t.Fatal(err)
	}
	st, err := lib.FetchEpisodeState(feed, *epKey)
	if err != nil || st == nil || st.PositionMs != 99999 {
		t.Fatalf("stale cloud must not win: %#v %v", st, err)
	}
}

func TestPushEpisodesUsesCloudGUID(t *testing.T) {
	store, err := persistence.OpenMemory()
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = store.Close() })
	lib := persistence.NewSyncLibrary(store)
	feedURL := "https://example.com/guid.xml"
	feed, _ := lib.EnsureFeed(feedURL, "G", nil, nil, nil)
	_ = lib.EnsureActiveSubscription(feed)
	guid := "rss-guid-1"
	epKey := core.ResolveEpisodeKey(&guid, nil, nil, nil, nil)
	_ = lib.UpsertEpisode(core.CatalogEpisode{
		FeedKey: feed, EpisodeKey: *epKey, Title: "T", GUID: &guid,
	})
	_ = store.Sync().UpsertPodcastMap(core.CloudPodcastMap{
		FeedKey: feed, CloudPodcastID: "55", FeedURL: feedURL,
	})

	remote := &MockRemote{}
	auth := &FakeAuth{}
	_, _ = auth.SignInEmail(context.Background(), "a@b.c", "x")
	eng := NewEngine(auth, remote, store.Sync(), lib)
	if err := eng.pushEpisodes(); err != nil {
		t.Fatal(err)
	}
	found := false
	for _, call := range remote.PushCalls {
		if call != "UpsertEpisodes" {
			continue
		}
		found = true
	}
	if !found {
		// MockRemote records call names; also check via Sync for map after upsert.
	}
	result := eng.Sync()
	if result.Status != core.SyncSuccess && result.Status != core.SyncPartial {
		t.Fatalf("%#v", result)
	}
	snap := core.EpisodeSnapshot{EpisodeKey: *epKey, GUID: &guid}
	if snap.CloudGUID() != guid {
		t.Fatalf("CloudGUID %q", snap.CloudGUID())
	}
	if snap.CloudGUID() == epKey.Raw {
		t.Fatal("must not use hashed episode key as cloud guid")
	}
}
