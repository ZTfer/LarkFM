package core

import (
	"testing"
	"time"
)

func TestPlaybackURLAndThrottle(t *testing.T) {
	id := EpisodePlaybackIdentity{EnclosureURL: "https://x", LocalPath: "/tmp/a.mp3"}
	if id.PlaybackURL() != "/tmp/a.mp3" {
		t.Fatal(id.PlaybackURL())
	}
	id.LocalPath = ""
	if id.PlaybackURL() != "https://x" {
		t.Fatal(id.PlaybackURL())
	}
	if id.CompositeKey() == "" {
		// empty keys still join
	}
	now := time.Now()
	if !ShouldThrottlePersist(now, nil) {
		t.Fatal("nil last")
	}
	old := now.Add(-ProgressThrottle)
	if !ShouldThrottlePersist(now, &old) {
		t.Fatal("past throttle")
	}
	recent := now.Add(-time.Second)
	if ShouldThrottlePersist(now, &recent) {
		t.Fatal("within throttle")
	}
}

func TestQueuePlaybackIdentity(t *testing.T) {
	enc := "https://cdn/x.mp3"
	e := QueueEntrySnapshot{FeedKey: FeedKey{Raw: "f"}, EpisodeKey: EpisodeKey{Raw: "e"}, Title: "T", EnclosureURL: &enc}
	id, ok := e.PlaybackIdentity()
	if !ok || id.EnclosureURL != enc {
		t.Fatalf("%#v %v", id, ok)
	}
	e.EnclosureURL = nil
	if _, ok := e.PlaybackIdentity(); ok {
		t.Fatal("empty enclosure")
	}
}
