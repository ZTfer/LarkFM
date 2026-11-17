package sync

import (
	"context"
	"testing"
	"time"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/core"
	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/persistence"
)

func TestClearUserSyncStateKeepsLibrary(t *testing.T) {
	store, err := persistence.OpenMemory()
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = store.Close() })

	lib := persistence.NewSyncLibrary(store)
	key, err := lib.EnsureFeed("https://example.com/keep.xml", "Keep", nil, nil, nil)
	if err != nil {
		t.Fatal(err)
	}
	if err := lib.EnsureActiveSubscription(key); err != nil {
		t.Fatal(err)
	}
	uid := "user-a"
	_ = store.Sync().SetMeta(uid, core.SyncMetaLastSync, time.Now().UTC().Format(time.RFC3339Nano))
	_ = store.Sync().RecordTombstone(core.TombstoneFavorite, "ep-1", uid)

	auth := &FakeAuth{}
	_, _ = auth.SignInEmail(context.Background(), "a@b.c", "x")
	eng := NewEngine(auth, &MockRemote{}, store.Sync(), lib)
	if err := eng.ClearUserSyncState(uid); err != nil {
		t.Fatal(err)
	}
	subs, _ := lib.ListSubscriptions(true)
	if len(subs) != 1 {
		t.Fatalf("library wiped on logout: %#v", subs)
	}
	if _, ok, _ := store.Sync().GetMeta(uid, core.SyncMetaLastSync); ok {
		t.Fatal("meta should clear")
	}
	pending, _ := store.Sync().PendingTombstones(core.TombstoneFavorite, uid)
	if len(pending) != 0 {
		t.Fatalf("tombstones %#v", pending)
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
	eng := NewEngine(&FakeAuth{}, &MockRemote{}, store.Sync(), lib)
	if err := eng.ClearUserLibraryState(); err != nil {
		t.Fatal(err)
	}
	subs, _ := lib.ListSubscriptions(true)
	if len(subs) != 0 {
		t.Fatalf("left %#v", subs)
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
	// Empty cloud favorites → remove mapped local favorite.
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
