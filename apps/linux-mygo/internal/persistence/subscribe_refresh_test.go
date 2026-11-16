package persistence

import (
	"os"
	"path/filepath"
	"runtime"
	"testing"
	"time"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/core"
	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/feeds"
)

func TestConfirmSubscribePersistsEpisodesAndPreviewCancelHasNoWrite(t *testing.T) {
	store, err := OpenMemory()
	if err != nil {
		t.Fatal(err)
	}
	defer store.Close()

	data := readFixtureXML(t, "feed-basic-rss20")
	parsed, err := feeds.ParseRSS(data, time.Now().UTC())
	if err != nil {
		t.Fatal(err)
	}

	// Preview path: parse only — library still empty.
	list, err := store.Subscriptions().ListSubscriptions(true)
	if err != nil {
		t.Fatal(err)
	}
	if len(list) != 0 {
		t.Fatalf("preview should not write, got %d", len(list))
	}

	snap, err := store.Subscriptions().ConfirmSubscribe("https://example.com/feed.xml", parsed, false, core.AutoDownloadOne)
	if err != nil {
		t.Fatal(err)
	}
	if snap.Feed == nil || snap.Feed.Title != "Basic Show" {
		t.Fatalf("%#v", snap.Feed)
	}
	eps, err := store.Subscriptions().ListEpisodes(snap.FeedKey, 10, 0)
	if err != nil {
		t.Fatal(err)
	}
	if len(eps) != 2 {
		t.Fatalf("episodes %d", len(eps))
	}

	// Idempotent confirm.
	again, err := store.Subscriptions().ConfirmSubscribe("https://example.com/feed.xml", parsed, false, core.AutoDownloadOne)
	if err != nil {
		t.Fatal(err)
	}
	if again.FeedKey != snap.FeedKey {
		t.Fatal("key drift")
	}
	list, err = store.Subscriptions().ListSubscriptions(false)
	if err != nil {
		t.Fatal(err)
	}
	if len(list) != 1 {
		t.Fatalf("dup subscribe %d", len(list))
	}
}

func TestApplyRefreshInsertsNewAndDeletePodcast(t *testing.T) {
	store, err := OpenMemory()
	if err != nil {
		t.Fatal(err)
	}
	defer store.Close()
	repo := store.Subscriptions()

	parsed, err := feeds.ParseRSS(readFixtureXML(t, "feed-basic-rss20"), time.Now().UTC())
	if err != nil {
		t.Fatal(err)
	}
	snap, err := repo.ConfirmSubscribe("https://example.com/feed.xml", parsed, false, core.AutoDownloadOne)
	if err != nil {
		t.Fatal(err)
	}

	// Second refresh with same items → no new inserts.
	result, err := repo.ApplyRefresh(snap.FeedKey, parsed, nil)
	if err != nil {
		t.Fatal(err)
	}
	if len(result.NewlyInsertedEpisodes) != 0 {
		t.Fatalf("new %d", len(result.NewlyInsertedEpisodes))
	}

	_, err = repo.CancelSubscription(snap.FeedKey)
	if err != nil {
		t.Fatal(err)
	}
	del, err := repo.DeletePodcast(snap.FeedKey)
	if err != nil {
		t.Fatal(err)
	}
	if del.RemovedEpisodes != 2 {
		t.Fatalf("removed %d", del.RemovedEpisodes)
	}
	if got, _ := repo.FetchSubscription(snap.FeedKey); got != nil {
		t.Fatal("still present")
	}
}

func readFixtureXML(t *testing.T, id string) []byte {
	t.Helper()
	_, file, _, ok := runtime.Caller(0)
	if !ok {
		t.Fatal("caller")
	}
	root := filepath.Clean(filepath.Join(filepath.Dir(file), "..", "..", "..", ".."))
	data, err := os.ReadFile(filepath.Join(root, "packages", "contracts", "feeds", "native-v1", "fixtures", id, "input.xml"))
	if err != nil {
		t.Fatal(err)
	}
	return data
}
