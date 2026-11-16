package persistence

import (
	"testing"
	"time"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/core"
)

func TestSearchTitlesCaseInsensitiveAndChinese(t *testing.T) {
	store, err := OpenMemory()
	if err != nil {
		t.Fatal(err)
	}
	defer store.Close()

	pub := time.Date(2024, 1, 2, 0, 0, 0, 0, time.UTC)
	enc := "https://cdn.example.com/a.mp3"
	_, err = store.Subscriptions().ConfirmSubscribe("https://example.com/feed.xml", core.ParsedFeed{
		Title: "Morning Tech Daily",
		Episodes: []core.ParsedEpisode{
			{
				EpisodeKey:   core.EpisodeKey{Raw: "ep1", Source: core.IdentityGUID},
				Title:        "Hello 世界 World",
				EnclosureURL: &enc,
				PubDate:      &pub,
			},
		},
		FetchedAt: time.Now().UTC(),
	}, false, core.AutoDownloadOne)
	if err != nil {
		t.Fatal(err)
	}

	res, err := store.Search().Search("morning", 50)
	if err != nil {
		t.Fatal(err)
	}
	if len(res.Podcasts) != 1 || res.Podcasts[0].Title != "Morning Tech Daily" {
		t.Fatalf("podcasts %#v", res.Podcasts)
	}

	res, err = store.Search().Search("世界", 50)
	if err != nil {
		t.Fatal(err)
	}
	if len(res.Episodes) != 1 || res.Episodes[0].Title != "Hello 世界 World" {
		t.Fatalf("episodes %#v", res.Episodes)
	}

	res, err = store.Search().Search("WORLD", 50)
	if err != nil {
		t.Fatal(err)
	}
	if len(res.Episodes) != 1 {
		t.Fatalf("case-insensitive episodes %#v", res.Episodes)
	}
}

func TestUpdateAutoDownload(t *testing.T) {
	store, err := OpenMemory()
	if err != nil {
		t.Fatal(err)
	}
	defer store.Close()

	snap, err := store.Subscriptions().ConfirmSubscribe("https://example.com/feed.xml", core.ParsedFeed{
		Title:     "Show",
		FetchedAt: time.Now().UTC(),
	}, false, core.AutoDownloadOne)
	if err != nil {
		t.Fatal(err)
	}
	updated, err := store.Subscriptions().UpdateAutoDownload(snap.FeedKey, true, core.AutoDownloadThree)
	if err != nil {
		t.Fatal(err)
	}
	if !updated.AutoDownloadEnabled || updated.AutoDownloadLimit != core.AutoDownloadThree {
		t.Fatalf("%#v", updated)
	}
}
