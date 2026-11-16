package playback

import (
	"path/filepath"
	"testing"
	"time"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/core"
	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/persistence"
)

func waitStatus(t *testing.T, ctrl *Controller, want core.PlaybackStatus) {
	t.Helper()
	deadline := time.Now().Add(2 * time.Second)
	for time.Now().Before(deadline) {
		if ctrl.Status() == want {
			return
		}
		time.Sleep(5 * time.Millisecond)
	}
	t.Fatalf("status %s want %s err=%q", ctrl.Status(), want, ctrl.LastError())
}

func TestPlayKeepsLatestGeneration(t *testing.T) {
	engine := NewFakeEngine()
	ctrl := NewController(engine, nil)
	a := l3Episode("a")
	b := l3Episode("b")
	_ = ctrl.Play(a)
	_ = ctrl.Play(b)
	waitStatus(t, ctrl, core.PlaybackPlaying)
	cur := ctrl.Current()
	if cur == nil || cur.EpisodeKey.Raw != "b" {
		t.Fatalf("current %#v", cur)
	}
}

func TestOnEndContinuesQueue(t *testing.T) {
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

	engine := NewFakeEngine()
	ctrl := NewController(engine, store.EpisodeStates())
	ctrl.AttachQueueHistory(store.Queue(), store.History())
	ctrl.SetContinuousPlay(true)

	if err := ctrl.Play(a); err != nil {
		t.Fatal(err)
	}
	waitStatus(t, ctrl, core.PlaybackPlaying)
	engine.FireEnd()
	waitStatus(t, ctrl, core.PlaybackPlaying)
	cur := ctrl.Current()
	if cur == nil || cur.EpisodeKey.Raw != "b" {
		t.Fatalf("current %#v", cur)
	}
}

func TestWarmPrefetch(t *testing.T) {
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

	engine := NewFakeEngine()
	ctrl := NewController(engine, store.EpisodeStates())
	ctrl.AttachQueueHistory(store.Queue(), store.History())
	ctrl.SetContinuousPlay(true)
	_ = ctrl.Play(a)
	waitStatus(t, ctrl, core.PlaybackPlaying)
	deadline := time.Now().Add(time.Second)
	for time.Now().Before(deadline) {
		if engine.WarmURL() == b.EnclosureURL {
			return
		}
		time.Sleep(5 * time.Millisecond)
	}
	t.Fatalf("warm url %q want %q", engine.WarmURL(), b.EnclosureURL)
}

func TestSeekToStartIfPast(t *testing.T) {
	ctrl := NewController(NewFakeEngine(), nil)
	_ = ctrl.Play(l3Episode("a"))
	waitStatus(t, ctrl, core.PlaybackPlaying)
	_ = ctrl.SeekMs(5000)
	if !ctrl.SeekToStartIfPast() {
		t.Fatal("expected seek")
	}
	if ctrl.PositionMs() != 0 {
		t.Fatalf("pos %d", ctrl.PositionMs())
	}
	if ctrl.SeekToStartIfPast() {
		t.Fatal("expected no-op near start")
	}
}
