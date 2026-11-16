package persistence

import (
	"path/filepath"
	"testing"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/core"
)

func TestDiskReopenPreservesSubscription(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "library.sqlite")

	store, err := Open(path)
	if err != nil {
		t.Fatal(err)
	}
	author := "Host"
	snap, err := store.Subscriptions().UpsertFeedAndSubscribe(
		"https://example.com/feed.xml",
		"Demo Podcast",
		&author,
	)
	if err != nil {
		t.Fatal(err)
	}
	if snap.Status != core.SubscriptionActive {
		t.Fatalf("status %s", snap.Status)
	}
	if err := store.Close(); err != nil {
		t.Fatal(err)
	}

	reopened, err := Open(path)
	if err != nil {
		t.Fatal(err)
	}
	defer reopened.Close()

	list, err := reopened.Subscriptions().ListSubscriptions(false)
	if err != nil {
		t.Fatal(err)
	}
	if len(list) != 1 {
		t.Fatalf("len=%d", len(list))
	}
	if list[0].Feed == nil || list[0].Feed.Title != "Demo Podcast" {
		t.Fatalf("feed %#v", list[0].Feed)
	}
	if list[0].FeedKey.Raw != core.FeedKeyFromCanonical("https://example.com/feed.xml").Raw {
		t.Fatalf("feedKey %s", list[0].FeedKey.Raw)
	}
}

func TestUpsertIsIdempotentAndCancelResubscribe(t *testing.T) {
	store, err := OpenMemory()
	if err != nil {
		t.Fatal(err)
	}
	defer store.Close()
	repo := store.Subscriptions()

	first, err := repo.UpsertFeedAndSubscribe("https://example.com/a", "A", nil)
	if err != nil {
		t.Fatal(err)
	}
	second, err := repo.UpsertFeedAndSubscribe("https://example.com/a", "A2", nil)
	if err != nil {
		t.Fatal(err)
	}
	if first.FeedKey != second.FeedKey {
		t.Fatal("keys diverged")
	}
	active, err := repo.ListSubscriptions(false)
	if err != nil {
		t.Fatal(err)
	}
	if len(active) != 1 || active[0].Feed.Title != "A2" {
		t.Fatalf("%#v", active)
	}

	cancelled, err := repo.CancelSubscription(first.FeedKey)
	if err != nil {
		t.Fatal(err)
	}
	if cancelled.Status != core.SubscriptionCancelled {
		t.Fatal(cancelled.Status)
	}
	active, err = repo.ListSubscriptions(false)
	if err != nil {
		t.Fatal(err)
	}
	if len(active) != 0 {
		t.Fatalf("still active %#v", active)
	}

	again, err := repo.Resubscribe(first.FeedKey)
	if err != nil {
		t.Fatal(err)
	}
	if again.Status != core.SubscriptionActive {
		t.Fatal(again.Status)
	}
}

func TestOpenRejectsEmptyPath(t *testing.T) {
	if _, err := Open(""); err == nil {
		t.Fatal("expected error")
	}
}
