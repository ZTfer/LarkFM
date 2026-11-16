package playback

import (
	"path/filepath"
	"testing"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/core"
	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/persistence"
)

func l3Episode(raw string) core.EpisodePlaybackIdentity {
	return core.EpisodePlaybackIdentity{
		FeedKey:      core.FeedKey{Raw: "feed"},
		EpisodeKey:   core.EpisodeKey{Raw: raw, Source: core.IdentityGUID},
		Title:        raw,
		EnclosureURL: "https://cdn.example.com/" + raw + ".mp3",
	}
}

func TestContinuousPlayConsumesQueue(t *testing.T) {
	store, err := persistence.Open(filepath.Join(t.TempDir(), "library.sqlite"))
	if err != nil {
		t.Fatal(err)
	}
	defer store.Close()

	a := l3Episode("a")
	b := l3Episode("b")
	enc := b.EnclosureURL
	if _, err := store.Queue().AddToEnd(core.QueueEntrySnapshot{
		FeedKey: b.FeedKey, EpisodeKey: b.EpisodeKey, Title: b.Title, EnclosureURL: &enc,
	}); err != nil {
		t.Fatal(err)
	}

	ctrl := NewController(NewFakeEngine(), store.EpisodeStates())
	ctrl.AttachQueueHistory(store.Queue(), store.History())
	ctrl.SetContinuousPlay(true)
	ctrl.SetSleepMode(core.SleepOff)

	if err := ctrl.Play(a); err != nil {
		t.Fatal(err)
	}
	waitStatus(t, ctrl, core.PlaybackPlaying)
	ctrl.HandleEnded()
	waitStatus(t, ctrl, core.PlaybackPlaying)
	cur := ctrl.Current()
	if cur == nil || cur.EpisodeKey.Raw != "b" {
		t.Fatalf("current %#v", cur)
	}
	list, _ := store.Queue().ListQueue()
	if len(list) != 0 {
		t.Fatalf("queue %#v", list)
	}
}

func TestSleepEndOfEpisodeBlocksContinuousPlay(t *testing.T) {
	store, err := persistence.OpenMemory()
	if err != nil {
		t.Fatal(err)
	}
	defer store.Close()

	a := l3Episode("a")
	b := l3Episode("b")
	enc := b.EnclosureURL
	if _, err := store.Queue().AddToEnd(core.QueueEntrySnapshot{
		FeedKey: b.FeedKey, EpisodeKey: b.EpisodeKey, Title: b.Title, EnclosureURL: &enc,
	}); err != nil {
		t.Fatal(err)
	}

	ctrl := NewController(NewFakeEngine(), store.EpisodeStates())
	ctrl.AttachQueueHistory(store.Queue(), store.History())
	ctrl.SetContinuousPlay(true)
	ctrl.SetSleepMode(core.SleepEndOfEpisode)

	if err := ctrl.Play(a); err != nil {
		t.Fatal(err)
	}
	waitStatus(t, ctrl, core.PlaybackPlaying)
	ctrl.HandleEnded()
	if ctrl.Status() != core.PlaybackPaused {
		t.Fatalf("status %s", ctrl.Status())
	}
	cur := ctrl.Current()
	if cur == nil || cur.EpisodeKey.Raw != "a" {
		t.Fatalf("should stay on a, got %#v", cur)
	}
	list, _ := store.Queue().ListQueue()
	if len(list) != 1 {
		t.Fatalf("queue should keep b, got %#v", list)
	}
}
