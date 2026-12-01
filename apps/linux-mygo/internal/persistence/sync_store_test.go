package persistence

import (
	"database/sql"
	"path/filepath"
	"testing"
	"time"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/core"
)

func TestSyncSchemaV7KeepsMappingsAndPendingDeletes(t *testing.T) {
	path := filepath.Join(t.TempDir(), "v6.sqlite")
	db, err := sql.Open("sqlite", path)
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	if _, err := db.Exec(schemaV1 + schemaV2 + schemaV3 + schemaV4 + schemaV5 + schemaV6 + `
CREATE TABLE schema_migrations (version INTEGER PRIMARY KEY, applied_at TEXT NOT NULL);
INSERT INTO schema_migrations VALUES (6, datetime('now'));
INSERT INTO cloud_podcast_map VALUES ('feed', 'podcast', 'https://example.test/feed', '2025-01-01T00:00:00Z');
INSERT INTO sync_meta VALUES ('user', 'last_sync_timestamp', '2025-01-01T00:00:00Z');
INSERT INTO sync_meta VALUES ('user', 'pushed_subscription_ids', 'podcast');
INSERT INTO sync_tombstones VALUES ('subscription', 'podcast', 'user', '2025-01-01T00:00:00Z');
`); err != nil {
		t.Fatal(err)
	}
	if err := db.Close(); err != nil {
		t.Fatal(err)
	}
	store, err := Open(path)
	if err != nil {
		t.Fatal(err)
	}
	defer store.Close()
	sync := store.Sync()
	mapping, err := sync.FetchPodcastMapByCloudID("podcast")
	if err != nil || mapping == nil || mapping.FeedKey.Raw != "feed" || mapping.ItunesID != "" {
		t.Fatalf("v6 podcast mapping: %v, %v", mapping, err)
	}
	if _, ok, err := sync.GetMeta("user", core.SyncMetaLastSync); err != nil || ok {
		t.Fatalf("first catalog pull needs an empty cursor: %v, %v", ok, err)
	}
	if pushed, ok, err := sync.GetMeta("user", core.SyncMetaPushedSubs); err != nil || !ok || pushed != "podcast" {
		t.Fatalf("v6 pushed subscriptions: %q, %v, %v", pushed, ok, err)
	}
	if pending, err := sync.PendingTombstones(core.TombstoneSubscription, "user"); err != nil || len(pending) != 1 || pending[0] != "podcast" {
		t.Fatalf("v6 pending deletes: %v, %v", pending, err)
	}
}

func TestSyncStoreMapsMetaTombstones(t *testing.T) {
	store, err := OpenMemory()
	if err != nil {
		t.Fatal(err)
	}
	defer store.Close()
	sync := store.Sync()
	feed := core.FeedKey{Raw: "fk"}
	ep := core.EpisodeKey{Raw: "ek"}

	if err := sync.UpsertPodcastMap(core.CloudPodcastMap{
		FeedKey: feed, CloudPodcastID: "cp", FeedURL: "https://f",
	}); err != nil {
		t.Fatal(err)
	}
	byFeed, err := sync.FetchPodcastMapByFeed(feed)
	if err != nil || byFeed == nil || byFeed.CloudPodcastID != "cp" {
		t.Fatalf("%#v %v", byFeed, err)
	}
	byCloud, err := sync.FetchPodcastMapByCloudID("cp")
	if err != nil || byCloud == nil {
		t.Fatal(err)
	}

	if err := sync.UpsertEpisodeMap(core.CloudEpisodeMap{
		FeedKey: feed, EpisodeKey: ep, CloudEpisodeID: "ce", CloudPodcastID: "cp",
		UpdatedAt: time.Now().UTC(),
	}); err != nil {
		t.Fatal(err)
	}
	comp := feed.Raw + "|" + ep.Raw
	em, err := sync.FetchEpisodeMapByComposite(comp)
	if err != nil || em == nil || em.CloudEpisodeID != "ce" {
		t.Fatalf("%#v %v", em, err)
	}
	em2, err := sync.FetchEpisodeMapByCloudID("ce")
	if err != nil || em2 == nil {
		t.Fatal(err)
	}

	if err := sync.RecordTombstone(core.TombstoneFavorite, "ce", "u1"); err != nil {
		t.Fatal(err)
	}
	pending, err := sync.PendingTombstones(core.TombstoneFavorite, "u1")
	if err != nil || len(pending) != 1 {
		t.Fatalf("%v %v", pending, err)
	}
	if err := sync.ResolveTombstones(core.TombstoneFavorite, "u1", pending); err != nil {
		t.Fatal(err)
	}
	pending, _ = sync.PendingTombstones(core.TombstoneFavorite, "u1")
	if len(pending) != 0 {
		t.Fatal(pending)
	}
	_ = sync.RecordTombstone(core.TombstoneSubscription, "cp", "u1")
	if err := sync.ClearTombstonesForUser("u1"); err != nil {
		t.Fatal(err)
	}

	if err := sync.SetMeta("u1", core.SyncMetaLastSync, time.Now().UTC().Format(time.RFC3339Nano)); err != nil {
		t.Fatal(err)
	}
	v, ok, err := sync.GetMeta("u1", core.SyncMetaLastSync)
	if err != nil || !ok || v == "" {
		t.Fatalf("%v %v %v", v, ok, err)
	}
	if err := sync.ClearMetaForUser("u1"); err != nil {
		t.Fatal(err)
	}
	_, ok, _ = sync.GetMeta("u1", core.SyncMetaLastSync)
	if ok {
		t.Fatal("meta cleared")
	}
	if JoinCSV([]string{"a", "b"}) != "a,b" {
		t.Fatal(JoinCSV([]string{"a", "b"}))
	}
	if len(SplitCSV("a, b,")) != 2 {
		t.Fatal(SplitCSV("a, b,"))
	}
}

func TestSyncLibraryBridge(t *testing.T) {
	store, err := OpenMemory()
	if err != nil {
		t.Fatal(err)
	}
	defer store.Close()
	lib := NewSyncLibrary(store)
	key, err := lib.EnsureFeed("https://example.com/feed.xml", "Show", nil, nil, nil)
	if err != nil {
		t.Fatal(err)
	}
	if err := lib.EnsureActiveSubscription(key); err != nil {
		t.Fatal(err)
	}
	enc := "https://cdn.example.com/a.mp3"
	epKey := core.EpisodeKey{Raw: "guid:1", Source: core.IdentityGUID}
	if err := lib.UpsertEpisode(core.CatalogEpisode{
		FeedKey: key, EpisodeKey: epKey, Title: "Ep", EnclosureURL: &enc,
	}); err != nil {
		t.Fatal(err)
	}
	eps, err := lib.ListEpisodes(key, 10, 0)
	if err != nil || len(eps) != 1 {
		t.Fatalf("%v %v", eps, err)
	}
	if err := lib.UpsertProgress(core.EpisodeStateSnapshot{
		FeedKey: key, EpisodeKey: epKey, PositionMs: 10, LastPlayedAt: time.Now().UTC(), Title: "Ep",
	}); err != nil {
		t.Fatal(err)
	}
	states, err := lib.ListEpisodeStates()
	if err != nil || len(states) != 1 {
		t.Fatalf("%v %v", states, err)
	}
	if err := lib.AddFavorite(core.FavoriteSnapshot{FeedKey: key, EpisodeKey: epKey, Title: "Ep"}); err != nil {
		t.Fatal(err)
	}
	favs, err := lib.ListFavorites()
	if err != nil || len(favs) != 1 {
		t.Fatal(err)
	}
	if err := lib.ReplaceQueue([]core.QueueEntrySnapshot{{
		FeedKey: key, EpisodeKey: epKey, Title: "Ep", EnclosureURL: &enc,
	}}); err != nil {
		t.Fatal(err)
	}
	q, err := lib.ListQueue()
	if err != nil || len(q) != 1 {
		t.Fatal(err)
	}
	if err := lib.UpsertHistory(core.ListeningHistorySnapshot{
		FeedKey: key, EpisodeKey: epKey, Title: "Ep", LastListenedAt: time.Now().UTC(),
	}); err != nil {
		t.Fatal(err)
	}
	subs, err := lib.ListSubscriptions(false)
	if err != nil || len(subs) != 1 {
		t.Fatal(err)
	}
	if err := lib.ClearUserState(); err != nil {
		t.Fatal(err)
	}
	subs, _ = lib.ListSubscriptions(true)
	if len(subs) != 0 {
		t.Fatalf("cleared %d", len(subs))
	}
}

func TestQueuePlayNextOrderingAndMarkRefreshFailure(t *testing.T) {
	store, err := OpenMemory()
	if err != nil {
		t.Fatal(err)
	}
	defer store.Close()
	enc := "https://x/a.mp3"
	a := core.QueueEntrySnapshot{
		FeedKey: core.FeedKey{Raw: "f"}, EpisodeKey: core.EpisodeKey{Raw: "a"}, Title: "A", EnclosureURL: &enc,
	}
	b := a
	b.EpisodeKey = core.EpisodeKey{Raw: "b"}
	b.Title = "B"
	if res, err := store.Queue().AddToEnd(a); err != nil || res != core.QueueInserted {
		t.Fatal(err)
	}
	if res, err := store.Queue().PlayNext(b); err != nil || res != core.QueueInserted {
		t.Fatalf("%v %v", res, err)
	}
	list, err := store.Queue().ListQueue()
	if err != nil || len(list) != 2 || list[0].EpisodeKey.Raw != "b" {
		t.Fatalf("%#v %v", list, err)
	}
	if res, err := store.Queue().PlayNext(b); err != nil || res != core.QueueAlreadyQueued {
		t.Fatalf("dup %v %v", res, err)
	}

	snap, err := store.Subscriptions().UpsertFeedAndSubscribe("https://example.com/f.xml", "T", nil)
	if err != nil {
		t.Fatal(err)
	}
	if err := store.Subscriptions().MarkRefreshFailure(snap.FeedKey, "boom"); err != nil {
		t.Fatal(err)
	}
	got, err := store.Subscriptions().FetchSubscription(snap.FeedKey)
	if err != nil || got == nil || got.LastRefreshError == nil || *got.LastRefreshError != "boom" {
		t.Fatalf("%#v %v", got, err)
	}
}
