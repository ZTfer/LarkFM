package sync

import (
	"testing"
	"time"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/core"
	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/persistence"
)

func TestMergeAndPushRoundTripWithLibrary(t *testing.T) {
	store, err := persistence.OpenMemory()
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = store.Close() })

	lib := persistence.NewSyncLibrary(store)
	feedURL := "https://example.com/feed.xml"
	feedKey, err := lib.EnsureFeed(feedURL, "Demo Show", nil, nil, nil)
	if err != nil {
		t.Fatal(err)
	}
	if err := lib.EnsureActiveSubscription(feedKey); err != nil {
		t.Fatal(err)
	}
	guid := "ep-1"
	epKey := core.ResolveEpisodeKey(&guid, nil, nil, nil, nil)
	if epKey == nil {
		t.Fatal("episode key")
	}
	enc := "https://example.com/a.mp3"
	if err := lib.UpsertEpisode(core.CatalogEpisode{
		FeedKey:      feedKey,
		EpisodeKey:   *epKey,
		Title:        "Episode 1",
		GUID:         &guid,
		EnclosureURL: &enc,
	}); err != nil {
		t.Fatal(err)
	}
	_ = lib.UpsertProgress(core.EpisodeStateSnapshot{
		FeedKey:      feedKey,
		EpisodeKey:   *epKey,
		PositionMs:   12000,
		LastPlayedAt: time.Now().UTC(),
		Title:        "Episode 1",
		EnclosureURL: &enc,
	})
	_ = lib.AddFavorite(core.FavoriteSnapshot{
		FeedKey: feedKey, EpisodeKey: *epKey, Title: "Episode 1", FavoritedAt: time.Now().UTC(),
	})

	// Seed cloud maps as if a prior push returned ids.
	_ = store.Sync().UpsertPodcastMap(core.CloudPodcastMap{
		FeedKey: feedKey, CloudPodcastID: "101", FeedURL: feedURL,
	})
	_ = store.Sync().UpsertEpisodeMap(core.CloudEpisodeMap{
		FeedKey: feedKey, EpisodeKey: *epKey, CloudEpisodeID: "201", CloudPodcastID: "101",
	})

	remote := &MockRemote{}
	auth := &FakeAuth{}
	_, _ = auth.SignInEmail(nil, "a@b.c", "x")
	eng := NewEngine(auth, remote, store.Sync(), lib)

	result := eng.Sync()
	if result.Status != core.SyncSuccess {
		t.Fatalf("%#v", result)
	}
	if len(remote.PushCalls) != 6 {
		t.Fatalf("push calls %#v", remote.PushCalls)
	}

	// Pull merge: subscription for known podcast map.
	remote2 := &MockRemote{
		Podcasts: []map[string]any{
			{"id": "101", "title": "Demo Show", "rss_urls": []any{feedURL}},
		},
		Episodes: []map[string]any{
			{"id": "201", "podcast_id": "101", "guid": "ep-1", "title": "Episode 1", "audio_url": enc},
		},
		Subscriptions: []map[string]any{
			{"podcast_id": "101"},
		},
		History: []map[string]any{
			{"episode_id": "201", "title": "Episode 1", "last_played_position_ms": 5000.0, "is_played": false},
		},
		Favorites: []map[string]any{
			{"episode_id": "201"},
		},
		Queue: []map[string]any{
			{"episode_id": "201", "position": 0.0},
		},
	}
	eng2 := NewEngine(auth, remote2, store.Sync(), lib)
	result2 := eng2.Sync()
	if result2.Status != core.SyncSuccess && result2.Status != core.SyncPartial {
		t.Fatalf("%#v", result2)
	}
	q, _ := lib.ListQueue()
	if len(q) != 1 {
		t.Fatalf("queue %#v", q)
	}
}

func TestClearUserStateRemovesSubscriptions(t *testing.T) {
	store, err := persistence.OpenMemory()
	if err != nil {
		t.Fatal(err)
	}
	defer store.Close()
	lib := persistence.NewSyncLibrary(store)
	key, err := lib.EnsureFeed("https://example.com/x.xml", "X", nil, nil, nil)
	if err != nil {
		t.Fatal(err)
	}
	_ = lib.EnsureActiveSubscription(key)
	if err := lib.ClearUserState(); err != nil {
		t.Fatal(err)
	}
	subs, _ := lib.ListSubscriptions(true)
	if len(subs) != 0 {
		t.Fatalf("left %#v", subs)
	}
}
