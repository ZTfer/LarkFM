package playback

import (
	"path/filepath"
	"testing"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/core"
	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/persistence"
)

// wait helpers live in async_test.go

func testEpisode() core.EpisodePlaybackIdentity {
	return core.EpisodePlaybackIdentity{
		FeedKey:      core.FeedKey{Raw: "feed1"},
		EpisodeKey:   core.EpisodeKey{Raw: "ep1", Source: core.IdentityGUID},
		Title:        "Episode One",
		EnclosureURL: "https://cdn.example.com/ep1.mp3",
	}
}

func TestPausePersistsPosition(t *testing.T) {
	store, err := persistence.Open(filepath.Join(t.TempDir(), "library.sqlite"))
	if err != nil {
		t.Fatal(err)
	}
	defer store.Close()

	engine := NewFakeEngine()
	ctrl := NewController(engine, store.EpisodeStates())
	ep := testEpisode()
	if err := ctrl.Play(ep); err != nil {
		t.Fatal(err)
	}
	waitStatus(t, ctrl, core.PlaybackPlaying)
	if err := ctrl.SeekMs(12_000); err != nil {
		t.Fatal(err)
	}
	if err := ctrl.Pause(); err != nil {
		t.Fatal(err)
	}
	if ctrl.Status() != core.PlaybackPaused {
		t.Fatalf("status %s", ctrl.Status())
	}
	st, err := store.EpisodeStates().FetchState(ep.FeedKey, ep.EpisodeKey)
	if err != nil || st == nil {
		t.Fatalf("%v %#v", err, st)
	}
	if st.PositionMs != 12_000 {
		t.Fatalf("persisted %d", st.PositionMs)
	}
}

func TestRestorePausedAfterReopen(t *testing.T) {
	path := filepath.Join(t.TempDir(), "library.sqlite")
	store, err := persistence.Open(path)
	if err != nil {
		t.Fatal(err)
	}
	ep := testEpisode()
	enc := ep.EnclosureURL
	if err := store.EpisodeStates().UpsertProgress(core.EpisodeStateSnapshot{
		FeedKey:      ep.FeedKey,
		EpisodeKey:   ep.EpisodeKey,
		PositionMs:   45_000,
		Title:        ep.Title,
		EnclosureURL: &enc,
	}); err != nil {
		t.Fatal(err)
	}
	_ = store.Close()

	reopened, err := persistence.Open(path)
	if err != nil {
		t.Fatal(err)
	}
	defer reopened.Close()

	ctrl := NewController(NewFakeEngine(), reopened.EpisodeStates())
	st, err := ctrl.RestoreMostRecent()
	if err != nil {
		t.Fatal(err)
	}
	if st == nil || st.PositionMs != 45_000 {
		t.Fatalf("%#v", st)
	}
	if ctrl.Status() != core.PlaybackPaused {
		t.Fatalf("status %s want paused (no autoplay)", ctrl.Status())
	}
	if ctrl.PositionMs() != 45_000 {
		t.Fatalf("engine pos %d", ctrl.PositionMs())
	}
	if ctrl.Current() == nil || ctrl.Current().Title != "Episode One" {
		t.Fatalf("%#v", ctrl.Current())
	}
}
