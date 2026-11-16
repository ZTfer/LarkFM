package core

import "testing"

type memSettings map[string]string

func (m memSettings) Get(key string) (string, bool, error) {
	v, ok := m[key]
	return v, ok, nil
}

func (m memSettings) Set(key, value string) error {
	m[key] = value
	return nil
}

func TestLoadPrefsNormalizes(t *testing.T) {
	m := memSettings{
		SettingPlaybackRate:       "1.4",
		SettingSkipBackSec:        "99",
		SettingRefreshIntervalMin: "45",
		SettingAutoDownloadLimit:  "3",
		SettingAutoDownloadDefault: "true",
		SettingContinuousPlay:     "0",
	}
	p := LoadPrefs(m)
	if p.PlaybackRate != 1.5 {
		t.Fatalf("rate %v", p.PlaybackRate)
	}
	if p.SkipBackSec != 15 {
		t.Fatalf("skip back %d", p.SkipBackSec)
	}
	if p.RefreshIntervalMin != 60 {
		t.Fatalf("refresh %d", p.RefreshIntervalMin)
	}
	if !p.AutoDownloadDefault || p.AutoDownloadLimit != AutoDownloadThree {
		t.Fatalf("auto %#v", p)
	}
	if p.ContinuousPlay {
		t.Fatal("continuous should be false")
	}
}
