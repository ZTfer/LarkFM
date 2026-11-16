package persistence

import (
	"fmt"
	"testing"
	"time"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/core"
)

// Lightweight L5 baseline: listing 1k episodes from one feed should stay snappy in-memory.
func TestListEpisodesBaseline1k(t *testing.T) {
	store, err := OpenMemory()
	if err != nil {
		t.Fatal(err)
	}
	defer store.Close()

	eps := make([]core.ParsedEpisode, 0, 1000)
	for i := 0; i < 1000; i++ {
		enc := fmt.Sprintf("https://cdn.example.com/%d.mp3", i)
		pub := time.Date(2024, 1, 1, 0, 0, 0, 0, time.UTC).Add(time.Duration(i) * time.Hour)
		eps = append(eps, core.ParsedEpisode{
			EpisodeKey:   core.EpisodeKey{Raw: fmt.Sprintf("ep-%d", i), Source: core.IdentityGUID},
			Title:        fmt.Sprintf("Episode %d", i),
			EnclosureURL: &enc,
			PubDate:      &pub,
		})
	}
	snap, err := store.Subscriptions().ConfirmSubscribe(
		"https://example.com/big.xml",
		core.ParsedFeed{Title: "Big", Episodes: eps, FetchedAt: time.Now().UTC()},
		false,
		core.AutoDownloadOne,
	)
	if err != nil {
		t.Fatal(err)
	}

	start := time.Now()
	list, err := store.Subscriptions().ListEpisodes(snap.FeedKey, 50, 0)
	elapsed := time.Since(start)
	if err != nil {
		t.Fatal(err)
	}
	if len(list) != 50 {
		t.Fatalf("len %d", len(list))
	}
	if elapsed > 200*time.Millisecond {
		t.Fatalf("ListEpisodes too slow: %s", elapsed)
	}
	t.Logf("ListEpisodes(50) after 1k seed: %s", elapsed)
}
