package core

import "time"

// SleepTimerMode selects when playback should stop advancing.
type SleepTimerMode string

const (
	SleepOff          SleepTimerMode = "off"
	SleepEndOfEpisode SleepTimerMode = "end_of_episode"
	SleepMinutes15    SleepTimerMode = "15"
	SleepMinutes30    SleepTimerMode = "30"
	SleepMinutes45    SleepTimerMode = "45"
	SleepMinutes60    SleepTimerMode = "60"
)

// SleepTimerMinutes returns the countdown length, or 0 when not a minutes mode.
func SleepTimerMinutes(mode SleepTimerMode) int {
	switch mode {
	case SleepMinutes15:
		return 15
	case SleepMinutes30:
		return 30
	case SleepMinutes45:
		return 45
	case SleepMinutes60:
		return 60
	default:
		return 0
	}
}

// SleepTimer gates continuous play when it fires.
type SleepTimer struct {
	Mode             SleepTimerMode
	FiresAt          *time.Time
	FiredBlockingNext bool
}

// NewSleepTimer starts inactive.
func NewSleepTimer() *SleepTimer {
	return &SleepTimer{Mode: SleepOff}
}

// SetMode configures the timer. Minutes modes schedule from now.
func (s *SleepTimer) SetMode(mode SleepTimerMode, now time.Time) {
	s.FiredBlockingNext = false
	s.Mode = mode
	s.FiresAt = nil
	if mins := SleepTimerMinutes(mode); mins > 0 {
		at := now.Add(time.Duration(mins) * time.Minute)
		s.FiresAt = &at
	}
}

// Cancel turns the timer off without pausing playback.
func (s *SleepTimer) Cancel() {
	s.Mode = SleepOff
	s.FiresAt = nil
}

// PollMinutes returns true when a minutes timer just fired (caller should pause).
func (s *SleepTimer) PollMinutes(now time.Time) bool {
	if SleepTimerMinutes(s.Mode) == 0 || s.FiresAt == nil {
		return false
	}
	if now.Before(*s.FiresAt) {
		return false
	}
	s.fire()
	return true
}

// HandleEpisodeEnded returns true when end-of-episode mode fires and blocks next.
func (s *SleepTimer) HandleEpisodeEnded() bool {
	if s.Mode != SleepEndOfEpisode {
		return false
	}
	s.fire()
	return true
}

// ClearFiredFlag allows the next continuous-play attempt after user action.
func (s *SleepTimer) ClearFiredFlag() {
	s.FiredBlockingNext = false
}

func (s *SleepTimer) fire() {
	s.FiredBlockingNext = true
	s.Mode = SleepOff
	s.FiresAt = nil
}
