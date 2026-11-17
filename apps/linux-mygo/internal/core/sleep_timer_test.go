package core

import (
	"testing"
	"time"
)

func TestSleepTimerMinutesModes(t *testing.T) {
	if SleepTimerMinutes(SleepMinutes15) != 15 || SleepTimerMinutes(SleepOff) != 0 {
		t.Fatal("minutes mapping")
	}
	now := time.Date(2026, 1, 1, 12, 0, 0, 0, time.UTC)
	s := NewSleepTimer()
	s.SetMode(SleepMinutes15, now)
	if s.FiresAt == nil || !s.FiresAt.Equal(now.Add(15*time.Minute)) {
		t.Fatalf("firesAt %#v", s.FiresAt)
	}
	if s.PollMinutes(now.Add(14 * time.Minute)) {
		t.Fatal("too early")
	}
	if !s.PollMinutes(now.Add(15 * time.Minute)) {
		t.Fatal("should fire")
	}
	if s.Mode != SleepOff || !s.FiredBlockingNext {
		t.Fatalf("%#v", s)
	}
	s.ClearFiredFlag()
	if s.FiredBlockingNext {
		t.Fatal("cleared")
	}
}

func TestSleepTimerEndOfEpisodeAndCancel(t *testing.T) {
	s := NewSleepTimer()
	s.SetMode(SleepEndOfEpisode, time.Now())
	if !s.HandleEpisodeEnded() || !s.FiredBlockingNext {
		t.Fatalf("%#v", s)
	}
	s.SetMode(SleepMinutes30, time.Now())
	s.Cancel()
	if s.Mode != SleepOff || s.FiresAt != nil {
		t.Fatalf("%#v", s)
	}
	if s.HandleEpisodeEnded() {
		t.Fatal("off should not fire")
	}
}
