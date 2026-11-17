package playback

import (
	"testing"
	"time"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/core"
	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/persistence"
)

func TestControllerPrefsSkipAndSleepAccessors(t *testing.T) {
	store, err := persistence.OpenMemory()
	if err != nil {
		t.Fatal(err)
	}
	defer store.Close()
	eng := NewFakeEngine()
	ctrl := NewController(eng, store.EpisodeStates())
	defer ctrl.Close()

	ctrl.ApplyPrefs(core.Prefs{
		ContinuousPlay: true, PlaybackRate: 1.5, SkipBackSec: 10, SkipForwardSec: 30,
	})
	if ctrl.Rate() != 1.5 || ctrl.SkipBackSec() != 10 || ctrl.SkipForwardSec() != 30 {
		t.Fatalf("rate/skip %v %d %d", ctrl.Rate(), ctrl.SkipBackSec(), ctrl.SkipForwardSec())
	}
	if !ctrl.ContinuousPlay() {
		t.Fatal("continuous")
	}
	ctrl.SetRate(2)
	ctrl.SetSkipSeconds(15, 45)
	if ctrl.Rate() != 2 || ctrl.SkipForwardSec() != 45 {
		t.Fatal("setters")
	}

	id := core.EpisodePlaybackIdentity{
		FeedKey: core.FeedKey{Raw: "f"}, EpisodeKey: core.EpisodeKey{Raw: "e"},
		Title: "T", EnclosureURL: "https://example.com/a.mp3",
	}
	if err := ctrl.Play(id); err != nil {
		t.Fatal(err)
	}
	deadline := time.Now().Add(2 * time.Second)
	for time.Now().Before(deadline) {
		if ctrl.Status() == core.PlaybackPlaying || ctrl.PositionMs() >= 0 {
			break
		}
		time.Sleep(10 * time.Millisecond)
	}
	_ = ctrl.SkipForward()
	_ = ctrl.SkipBack()
	if ctrl.SleepTimer() == nil {
		t.Fatal("sleep timer")
	}
	ctrl.SleepTimer().SetMode(core.SleepMinutes15, time.Now())
}
