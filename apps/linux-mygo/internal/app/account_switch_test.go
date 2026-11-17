package app

import (
	"context"
	"path/filepath"
	"testing"
	"time"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/core"
	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/persistence"
	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/playback"
	lfmsync "github.com/ZTfer/LarkFM/apps/linux-mygo/internal/sync"
)

func TestAccountSwitchClearsLibraryLogoutKeepsIt(t *testing.T) {
	authA := &lfmsync.FakeAuth{UserID: "user-a"}
	s := NewServices(
		WithStorePath(filepath.Join(t.TempDir(), "lib.sqlite")),
		WithEngine(playback.NewFakeEngine()),
		WithAuth(authA),
		WithRemote(&lfmsync.MockRemote{}),
	)
	defer s.Close()
	s.Bootstrap()
	if s.Phase() != PhaseReady {
		t.Fatalf("phase %s %s", s.Phase(), s.LastError())
	}
	ctx := context.Background()
	if err := s.SignInEmail(ctx, "a@b.c", "x"); err != nil {
		t.Fatal(err)
	}

	s.mu.Lock()
	store := s.store
	s.mu.Unlock()
	if store == nil {
		t.Fatal("nil store")
	}
	lib := persistence.NewSyncLibrary(store)
	feedKey, err := lib.EnsureFeed("https://example.com/switch.xml", "Switch Show", nil, nil, nil)
	if err != nil {
		t.Fatal(err)
	}
	if err := lib.EnsureActiveSubscription(feedKey); err != nil {
		t.Fatal(err)
	}
	s.refreshCounts()
	if s.SubscriptionCount() == 0 {
		t.Fatal("expected subscription")
	}

	if err := s.SignOut(ctx); err != nil {
		t.Fatal(err)
	}
	if s.SubscriptionCount() == 0 {
		t.Fatal("logout must keep library")
	}

	authB := &lfmsync.FakeAuth{UserID: "user-b"}
	s.mu.Lock()
	oldSched := s.syncSched
	s.auth = authB
	s.syncEngine = lfmsync.NewEngine(authB, &lfmsync.MockRemote{}, store.Sync(), lib)
	s.syncSched = lfmsync.NewScheduler(s.syncEngine)
	s.mu.Unlock()
	if oldSched != nil {
		oldSched.StopPeriodic()
	}

	if err := s.SignInEmail(ctx, "b@b.c", "x"); err != nil {
		t.Fatal(err)
	}
	if s.SubscriptionCount() != 0 {
		t.Fatalf("account switch should clear library, got %d", s.SubscriptionCount())
	}
	// Drain periodic sync before Close.
	s.mu.Lock()
	sched := s.syncSched
	s.mu.Unlock()
	if sched != nil {
		sched.StopPeriodic()
	}
}

func TestRemoveFavoriteAndQueueRecordTombstones(t *testing.T) {
	auth := &lfmsync.FakeAuth{}
	s := NewServices(
		WithStorePath(filepath.Join(t.TempDir(), "lib.sqlite")),
		WithEngine(playback.NewFakeEngine()),
		WithAuth(auth),
		WithRemote(&lfmsync.MockRemote{}),
	)
	defer s.Close()
	s.Bootstrap()
	ctx := context.Background()
	if err := s.SignInEmail(ctx, "a@b.c", "x"); err != nil {
		t.Fatal(err)
	}

	feed := core.FeedKey{Raw: "feed"}
	ep := core.EpisodeKey{Raw: "ep", Source: core.IdentityGUID}
	s.mu.Lock()
	store := s.store
	s.mu.Unlock()
	if store == nil {
		t.Fatal("nil store")
	}
	_ = store.Sync().UpsertEpisodeMap(core.CloudEpisodeMap{
		FeedKey: feed, EpisodeKey: ep, CloudEpisodeID: "ce", CloudPodcastID: "cp",
	})
	_ = store.Favorites().AddFavorite(core.FavoriteSnapshot{
		FeedKey: feed, EpisodeKey: ep, Title: "T", FavoritedAt: time.Now().UTC(),
	})
	if _, err := store.Queue().AddToEnd(core.QueueEntrySnapshot{
		FeedKey: feed, EpisodeKey: ep, Title: "T",
	}); err != nil {
		t.Fatal(err)
	}

	if err := s.RemoveFavorite(feed, ep); err != nil {
		t.Fatal(err)
	}
	if err := s.RemoveFromQueue(feed, ep); err != nil {
		t.Fatal(err)
	}
	uid := auth.Session().UserID
	favPending, _ := store.Sync().PendingTombstones(core.TombstoneFavorite, uid)
	queuePending, _ := store.Sync().PendingTombstones(core.TombstoneQueue, uid)
	if len(favPending) != 1 || favPending[0] != "ce" {
		t.Fatalf("fav tombstones %#v", favPending)
	}
	if len(queuePending) != 1 || queuePending[0] != "ce" {
		t.Fatalf("queue tombstones %#v", queuePending)
	}
	s.mu.Lock()
	sched := s.syncSched
	s.mu.Unlock()
	if sched != nil {
		sched.StopPeriodic()
	}
}
