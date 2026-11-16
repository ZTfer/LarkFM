package core

import (
	"strconv"
	"strings"
)

const (
	SettingContinuousPlay      = "continuous_play"
	SettingPlaybackRate        = "playback_rate"
	SettingSkipBackSec         = "skip_back_sec"
	SettingSkipForwardSec      = "skip_forward_sec"
	SettingRefreshIntervalMin  = "refresh_interval_min"
	SettingAutoDownloadDefault = "auto_download_default"
	SettingAutoDownloadLimit   = "auto_download_limit"
)

// PlaybackRateOptions are MVP-allowed rates.
var PlaybackRateOptions = []float64{0.5, 0.75, 1, 1.25, 1.5, 1.75, 2}

// SkipSecondOptions are MVP-allowed skip lengths.
var SkipSecondOptions = []int{10, 15, 30, 45, 60}

// RefreshIntervalOptions are minutes; 0 disables auto refresh.
var RefreshIntervalOptions = []int{0, 30, 60, 120, 360}

// Prefs is the decoded application preference snapshot.
type Prefs struct {
	ContinuousPlay      bool
	PlaybackRate        float64
	SkipBackSec         int
	SkipForwardSec      int
	RefreshIntervalMin  int
	AutoDownloadDefault bool
	AutoDownloadLimit   AutoDownloadLimit
}

// DefaultPrefs returns MVP baseline preferences.
func DefaultPrefs() Prefs {
	return Prefs{
		ContinuousPlay:      true,
		PlaybackRate:        1,
		SkipBackSec:         15,
		SkipForwardSec:      30,
		RefreshIntervalMin:  60,
		AutoDownloadDefault: false,
		AutoDownloadLimit:   AutoDownloadOne,
	}
}

// LoadPrefs reads and validates settings from a repository.
func LoadPrefs(repo SettingsRepository) Prefs {
	p := DefaultPrefs()
	if repo == nil {
		return p
	}
	if v, ok, err := repo.Get(SettingContinuousPlay); err == nil && ok {
		p.ContinuousPlay = v != "0" && !strings.EqualFold(v, "false")
	}
	if v, ok, err := repo.Get(SettingPlaybackRate); err == nil && ok {
		if f, err := strconv.ParseFloat(v, 64); err == nil {
			p.PlaybackRate = NormalizePlaybackRate(f)
		}
	}
	if v, ok, err := repo.Get(SettingSkipBackSec); err == nil && ok {
		if n, err := strconv.Atoi(v); err == nil {
			p.SkipBackSec = NormalizeSkipSeconds(n, 15)
		}
	}
	if v, ok, err := repo.Get(SettingSkipForwardSec); err == nil && ok {
		if n, err := strconv.Atoi(v); err == nil {
			p.SkipForwardSec = NormalizeSkipSeconds(n, 30)
		}
	}
	if v, ok, err := repo.Get(SettingRefreshIntervalMin); err == nil && ok {
		if n, err := strconv.Atoi(v); err == nil {
			p.RefreshIntervalMin = NormalizeRefreshInterval(n)
		}
	}
	if v, ok, err := repo.Get(SettingAutoDownloadDefault); err == nil && ok {
		p.AutoDownloadDefault = v == "1" || strings.EqualFold(v, "true")
	}
	if v, ok, err := repo.Get(SettingAutoDownloadLimit); err == nil && ok {
		if n, err := strconv.Atoi(v); err == nil {
			p.AutoDownloadLimit = NormalizeAutoDownloadLimit(n)
		}
	}
	return p
}

// NormalizePlaybackRate snaps to an allowed rate.
func NormalizePlaybackRate(v float64) float64 {
	best := 1.0
	bestDiff := absFloat(v - best)
	for _, opt := range PlaybackRateOptions {
		d := absFloat(v - opt)
		if d < bestDiff {
			best = opt
			bestDiff = d
		}
	}
	return best
}

// NormalizeSkipSeconds snaps to an allowed skip length.
func NormalizeSkipSeconds(v, fallback int) int {
	for _, opt := range SkipSecondOptions {
		if opt == v {
			return v
		}
	}
	return fallback
}

// NormalizeRefreshInterval snaps to an allowed interval.
func NormalizeRefreshInterval(v int) int {
	for _, opt := range RefreshIntervalOptions {
		if opt == v {
			return v
		}
	}
	return 60
}

// NormalizeAutoDownloadLimit snaps to 1/3/5.
func NormalizeAutoDownloadLimit(v int) AutoDownloadLimit {
	switch AutoDownloadLimit(v) {
	case AutoDownloadOne, AutoDownloadThree, AutoDownloadFive:
		return AutoDownloadLimit(v)
	default:
		return AutoDownloadOne
	}
}

func absFloat(v float64) float64 {
	if v < 0 {
		return -v
	}
	return v
}
