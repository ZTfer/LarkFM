package sync

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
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
	if identity, ok := q[0].PlaybackIdentity(); !ok || identity.Title != "Episode 1" || identity.EnclosureURL != enc {
		t.Fatalf("synced queue is missing catalog metadata: %+v", q[0])
	}
	favorites, err := lib.ListFavorites()
	if err != nil || len(favorites) != 1 || favorites[0].EnclosureURL == nil || *favorites[0].EnclosureURL != enc {
		t.Fatalf("synced favorites missing catalog metadata: %+v, %v", favorites, err)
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

func TestPushUsesUUIDsAndPreservesCatalogConflictKeys(t *testing.T) {
	const legacyPodID = "0b438884-d2e7-4b80-9ce7-caa116df91c4"
	const newPodID = "e44afe69-77ad-4b59-9cb4-002a7d51fa37"
	const legacyEpisodeID = "0b438884-d2e7-4b80-9ce7-caa116df91c5"
	const newEpisodeID = "e44afe69-77ad-4b59-9cb4-002a7d51fa38"

	store, err := persistence.OpenMemory()
	if err != nil {
		t.Fatal(err)
	}
	defer store.Close()
	lib := persistence.NewSyncLibrary(store)
	legacyURL := "https://example.test/legacy"
	legacyFeed, err := lib.EnsureFeed(legacyURL, "Legacy", nil, nil, nil)
	if err != nil {
		t.Fatal(err)
	}
	newFeed, err := lib.EnsureFeed("https://example.test/new", "New", nil, nil, nil)
	if err != nil {
		t.Fatal(err)
	}
	guid := "shared-guid"
	episodeKey := *core.ResolveEpisodeKey(&guid, nil, nil, nil, nil)
	for _, feed := range []core.FeedKey{legacyFeed, newFeed} {
		if err := lib.EnsureActiveSubscription(feed); err != nil {
			t.Fatal(err)
		}
		if err := lib.UpsertEpisode(core.CatalogEpisode{
			FeedKey: feed, EpisodeKey: episodeKey, Title: "Episode", GUID: &guid,
		}); err != nil {
			t.Fatal(err)
		}
	}
	merge := &LibraryMerge{Store: store.Sync(), Lib: lib}
	legacyItunesID := "lfm:" + legacyFeed.Raw
	if err := merge.MergePodcasts([]map[string]any{{
		"id": legacyPodID, "itunes_id": legacyItunesID, "title": "Legacy", "rss_urls": []string{legacyURL},
	}}); err != nil {
		t.Fatal(err)
	}
	if err := lib.UpsertProgress(core.EpisodeStateSnapshot{
		FeedKey: legacyFeed, EpisodeKey: episodeKey, PositionMs: 1200, Title: "Episode", LastPlayedAt: time.Now(),
	}); err != nil {
		t.Fatal(err)
	}
	if err := lib.AddFavorite(core.FavoriteSnapshot{FeedKey: legacyFeed, EpisodeKey: episodeKey, Title: "Episode"}); err != nil {
		t.Fatal(err)
	}
	if err := lib.ReplaceQueue([]core.QueueEntrySnapshot{{FeedKey: legacyFeed, EpisodeKey: episodeKey, Title: "Episode"}}); err != nil {
		t.Fatal(err)
	}

	seen := make(chan string, 12)
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		table := strings.TrimPrefix(r.URL.Path, "/rest/v1/")
		if r.Method == http.MethodGet || table == "profiles" {
			_, _ = w.Write([]byte("[]"))
			return
		}
		if table == "rpc/native_sync_snapshot" {
			empty := []map[string]any{}
			_ = json.NewEncoder(w).Encode(pullSnapshot{CapturedAt: time.Now(), Podcasts: empty, Episodes: empty,
				Subscriptions: empty, History: empty, Favorites: empty, Queue: empty})
			return
		}
		seen <- table
		var rows []map[string]any
		if err := json.NewDecoder(r.Body).Decode(&rows); err != nil {
			t.Error(err)
			http.Error(w, "invalid payload", http.StatusBadRequest)
			return
		}
		switch table {
		case "podcasts":
			if r.URL.Query().Get("on_conflict") != "owner_id,itunes_id" {
				t.Error("podcast conflict key must include the account")
			}
			for _, row := range rows {
				if row["owner_id"] != "test-user" {
					t.Errorf("missing podcast owner: %v", row)
				}
				switch row["itunes_id"] {
				case legacyItunesID:
					row["id"] = legacyPodID
				case "fk:" + newFeed.Raw:
					row["id"] = newPodID
				default:
					t.Errorf("unexpected catalog conflict key: %v", row)
				}
			}
		case "episodes":
			for _, row := range rows {
				switch row["podcast_id"] {
				case legacyPodID:
					row["id"] = legacyEpisodeID
				case newPodID:
					row["id"] = newEpisodeID
				default:
					t.Errorf("unexpected podcast ID: %v", row)
				}
			}
		case "user_podcast_subscriptions":
			if len(rows) != 2 {
				t.Errorf("subscriptions: %v", rows)
			}
			for _, row := range rows {
				if row["podcast_id"] != legacyPodID && row["podcast_id"] != newPodID {
					t.Errorf("unexpected subscription ID: %v", row)
				}
			}
		case "playback_history", "favorites", "queue_items":
			if len(rows) != 1 || rows[0]["episode_id"] != legacyEpisodeID {
				t.Errorf("%s: %v", table, rows)
			}
		}
		_ = json.NewEncoder(w).Encode(rows)
	}))
	defer srv.Close()
	remote := NewPostgRESTRemote(Config{URL: srv.URL, AnonKey: "anon"}, func() (string, string, bool) {
		return "token", "test-user", true
	})
	auth := &FakeAuth{}
	if _, err := auth.SignInEmail(nil, "a@b.c", "x"); err != nil {
		t.Fatal(err)
	}
	engine := NewEngine(auth, remote, store.Sync(), lib)
	if result := engine.Sync(); result.Status != core.SyncSuccess {
		t.Fatalf("sync: %#v", result)
	}
	if len(seen) != 6 {
		t.Fatalf("some tables were skipped: got %d requests", len(seen))
	}
	for feed, want := range map[core.FeedKey]string{legacyFeed: legacyEpisodeID, newFeed: newEpisodeID} {
		row, err := store.Sync().FetchEpisodeMapByComposite(feed.Raw + "|" + episodeKey.Raw)
		if err != nil || row == nil || row.CloudEpisodeID != want {
			t.Fatalf("mapping for %s: %v, %v", feed, row, err)
		}
	}
}

func TestMigratedQueueRespectsRemoteRemoval(t *testing.T) {
	store, err := persistence.OpenMemory()
	if err != nil {
		t.Fatal(err)
	}
	defer store.Close()
	lib := persistence.NewSyncLibrary(store)
	merge := &LibraryMerge{Store: store.Sync(), Lib: lib}
	oldPodcast := map[string]any{"id": "old-podcast", "rss_urls": []string{"https://example.test/feed"}}
	oldEpisode := map[string]any{"id": "old-episode", "podcast_id": "old-podcast", "guid": "episode", "title": "Episode", "audio_url": "https://example.test/episode.mp3"}
	if err := merge.MergePodcasts([]map[string]any{oldPodcast}); err != nil {
		t.Fatal(err)
	}
	if err := merge.MergeEpisodes([]map[string]any{oldEpisode}); err != nil {
		t.Fatal(err)
	}
	if err := merge.MergeQueueItems([]map[string]any{{"episode_id": "old-episode", "position": 0}}, "user"); err != nil {
		t.Fatal(err)
	}
	if raw, _, err := store.Sync().GetMeta("user", core.SyncMetaPushedQueue); err != nil || raw != "old-episode" {
		t.Fatalf("old metadata: %q %v", raw, err)
	}
	// Another device removed the queue item. A favorite still references the same episode.
	oldPodcast["id"], oldPodcast["legacy_id"] = "new-podcast", "old-podcast"
	oldEpisode["id"], oldEpisode["podcast_id"], oldEpisode["legacy_id"] = "new-episode", "new-podcast", "old-episode"
	delete(oldPodcast, "rss_urls")
	delete(oldEpisode, "audio_url")
	oldEpisode["guid"] = "legacy-redacted:placeholder"
	snapshot := pullSnapshot{Podcasts: []map[string]any{oldPodcast}, Episodes: []map[string]any{oldEpisode}}
	engine := NewEngine(nil, nil, store.Sync(), lib)
	if err := engine.remapLegacyMembership(snapshot, "user"); err != nil {
		t.Fatal(err)
	}
	if err := engine.remapLegacyMembership(snapshot, "user"); err != nil {
		t.Fatal(err)
	}
	if err := merge.MergePodcasts(snapshot.Podcasts); err != nil {
		t.Fatal(err)
	}
	if err := merge.MergeEpisodes(snapshot.Episodes); err != nil {
		t.Fatal(err)
	}
	if err := merge.MergeQueueItems(nil, "user"); err != nil {
		t.Fatal(err)
	}
	if items, err := lib.ListQueue(); err != nil || len(items) != 0 {
		t.Fatalf("queue item deleted remotely survived the migrated snapshot: %+v %v", items, err)
	}
}
