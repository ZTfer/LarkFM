package persistence_test

import (
	"path/filepath"
	"testing"
	"time"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/core"
	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/persistence"
)

func testEp() (core.FeedKey, core.EpisodeKey) {
	return core.FeedKey{Raw: "feed"}, core.EpisodeKey{Raw: "ep1", Source: core.IdentityGUID}
}

func TestQueuePlayNextPersistAndDequeue(t *testing.T) {
	path := filepath.Join(t.TempDir(), "library.sqlite")
	store, err := persistence.Open(path)
	if err != nil {
		t.Fatal(err)
	}
	feed, ep := testEp()
	enc := "https://cdn.example.com/a.mp3"
	entry := core.QueueEntrySnapshot{
		FeedKey: feed, EpisodeKey: ep, Title: "One", EnclosureURL: &enc, SortIndex: 0,
	}
	if res, err := store.Queue().AddToEnd(entry); err != nil || res != core.QueueInserted {
		t.Fatalf("%v %v", res, err)
	}
	if res, err := store.Queue().AddToEnd(entry); err != nil || res != core.QueueAlreadyQueued {
		t.Fatalf("dup %v %v", res, err)
	}
	_ = store.Close()

	reopened, err := persistence.Open(path)
	if err != nil {
		t.Fatal(err)
	}
	defer reopened.Close()
	list, err := reopened.Queue().ListQueue()
	if err != nil || len(list) != 1 || list[0].Title != "One" {
		t.Fatalf("%v %#v", err, list)
	}
	front, err := reopened.Queue().DequeueFront()
	if err != nil || front == nil || front.Title != "One" {
		t.Fatalf("%v %#v", err, front)
	}
	list, _ = reopened.Queue().ListQueue()
	if len(list) != 0 {
		t.Fatalf("remaining %#v", list)
	}
}

func TestFavoritesAndHistoryClearKeepsProgress(t *testing.T) {
	store, err := persistence.OpenMemory()
	if err != nil {
		t.Fatal(err)
	}
	defer store.Close()
	feed, ep := testEp()
	enc := "https://x/a.mp3"
	if err := store.Favorites().AddFavorite(core.FavoriteSnapshot{
		FeedKey: feed, EpisodeKey: ep, Title: "T", EnclosureURL: &enc,
	}); err != nil {
		t.Fatal(err)
	}
	if err := store.History().UpsertHistory(core.ListeningHistorySnapshot{
		FeedKey: feed, EpisodeKey: ep, Title: "T", EnclosureURL: &enc, LastListenedAt: time.Now().UTC(),
	}); err != nil {
		t.Fatal(err)
	}
	if err := store.EpisodeStates().UpsertProgress(core.EpisodeStateSnapshot{
		FeedKey: feed, EpisodeKey: ep, PositionMs: 900, Title: "T", LastPlayedAt: time.Now().UTC(),
	}); err != nil {
		t.Fatal(err)
	}
	if err := store.History().ClearHistory(); err != nil {
		t.Fatal(err)
	}
	hist, _ := store.History().ListHistory(10)
	if len(hist) != 0 {
		t.Fatalf("history %#v", hist)
	}
	favs, _ := store.Favorites().ListFavorites()
	if len(favs) != 1 {
		t.Fatalf("favs %#v", favs)
	}
	st, _ := store.EpisodeStates().FetchState(feed, ep)
	if st == nil || st.PositionMs != 900 {
		t.Fatalf("%#v", st)
	}
}
