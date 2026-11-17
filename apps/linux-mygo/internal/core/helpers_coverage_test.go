package core

import (
	"errors"
	"testing"
	"time"
)

func TestContractAndStoreErrors(t *testing.T) {
	if ErrEmptyURL().Error() != "empty-url" {
		t.Fatal(ErrEmptyURL())
	}
	if ErrUnsupportedScheme("ftp").Error() == "" {
		t.Fatal("scheme")
	}
	if ErrInvalidURL("::").Error() == "" || ErrUnsupportedFeed().Error() == "" || ErrMalformedXML().Error() == "" {
		t.Fatal("codes")
	}
	inner := errors.New("disk")
	se := &StoreError{Op: "open", Err: inner}
	if se.Error() == "" || !errors.Is(se, inner) {
		t.Fatalf("%v unwrap", se)
	}
	ce := &ContractError{Code: "x", Message: ""}
	if ce.Error() != "x" {
		t.Fatal(ce.Error())
	}
}

func TestCompositeKeysAndSyncHelpers(t *testing.T) {
	feed := FeedKey{Raw: "f"}
	ep := EpisodeKey{Raw: "e", Source: IdentityGUID}
	if feed.String() != "f" || feed.IsZero() {
		t.Fatal(feed)
	}
	if (FeedKey{}).IsZero() != true {
		t.Fatal("zero")
	}
	if ep.String() != "e" {
		t.Fatal(ep)
	}
	if HashMaterialDate(time.Date(2024, 1, 2, 3, 4, 5, 0, time.UTC)) != "2024-01-02T03:04:05Z" {
		t.Fatal(HashMaterialDate(time.Now()))
	}
	if SyntheticItunesID(feed) != "lfm:f" {
		t.Fatal(SyntheticItunesID(feed))
	}
	if !(SyncResult{Status: SyncSuccess}).CursorAdvanced() {
		t.Fatal("cursor")
	}
	if (SyncResult{Status: SyncPartial}).CursorAdvanced() {
		t.Fatal("partial")
	}

	job := DownloadJobSnapshot{FeedKey: feed, EpisodeKey: ep}
	asset := DownloadAssetSnapshot{FeedKey: feed, EpisodeKey: ep}
	if job.CompositeKey() != "f|e" || asset.CompositeKey() != "f|e" {
		t.Fatal("download keys")
	}
	fav := FavoriteSnapshot{FeedKey: feed, EpisodeKey: ep}
	hist := ListeningHistorySnapshot{FeedKey: feed, EpisodeKey: ep}
	q := QueueEntrySnapshot{FeedKey: feed, EpisodeKey: ep}
	st := EpisodeStateSnapshot{FeedKey: feed, EpisodeKey: ep}
	cm := CloudEpisodeMap{FeedKey: feed, EpisodeKey: ep}
	cat := CatalogEpisode{FeedKey: feed, EpisodeKey: ep}
	for _, k := range []string{fav.CompositeKey(), hist.CompositeKey(), q.CompositeKey(), st.CompositeKey(), cm.CompositeKey(), cat.CompositeKey()} {
		if k != "f|e" {
			t.Fatalf("key %s", k)
		}
	}
	key, canonical, err := FeedKeyFromRawURL("https://Example.COM/Feed/")
	if err != nil || key.IsZero() || canonical == "" {
		t.Fatalf("%v %v %v", key, canonical, err)
	}
	if SleepTimerMinutes(SleepMinutes45) != 45 || SleepTimerMinutes(SleepMinutes60) != 60 {
		t.Fatal("minutes")
	}
	if NormalizeAutoDownloadLimit(99) != AutoDownloadOne {
		t.Fatal("normalize limit")
	}
}
