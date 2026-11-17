package platform

import (
	"errors"
	"path/filepath"
	"testing"
)

func TestDataDirBranches(t *testing.T) {
	getenv := func(k string) string {
		switch k {
		case "LARKFM_DATA_DIR":
			return ""
		case "XDG_DATA_HOME":
			return "/xdg"
		default:
			return ""
		}
	}
	home := func() (string, error) { return "/home/u", nil }
	cfg := func() (string, error) { return "/cfg", nil }

	linux, err := dataDir("linux", getenv, home, cfg)
	if err != nil || linux != filepath.Join("/xdg", "LarkFM") {
		t.Fatalf("linux xdg %s %v", linux, err)
	}
	linuxHome, err := dataDir("linux", func(string) string { return "" }, home, cfg)
	if err != nil || linuxHome != filepath.Join("/home/u", ".local", "share", "LarkFM") {
		t.Fatalf("linux home %s %v", linuxHome, err)
	}
	darwin, err := dataDir("darwin", func(string) string { return "" }, home, cfg)
	if err != nil || !stringsHasSuffix(darwin, filepath.Join("Library", "Application Support", "LarkFM")) {
		t.Fatalf("darwin %s %v", darwin, err)
	}
	other, err := dataDir("windows", func(string) string { return "" }, home, cfg)
	if err != nil || other != filepath.Join("/cfg", "LarkFM") {
		t.Fatalf("other %s %v", other, err)
	}
	override, err := dataDir("linux", func(k string) string {
		if k == "LARKFM_DATA_DIR" {
			return "/override"
		}
		return ""
	}, home, cfg)
	if err != nil || override != "/override" {
		t.Fatalf("override %s %v", override, err)
	}
	if _, err := dataDir("linux", func(string) string { return "" }, func() (string, error) {
		return "", errors.New("no home")
	}, cfg); err == nil {
		t.Fatal("expected home error")
	}
	if _, err := dataDir("windows", func(string) string { return "" }, home, func() (string, error) {
		return "", errors.New("no cfg")
	}); err == nil {
		t.Fatal("expected cfg error")
	}
}

func stringsHasSuffix(s, suffix string) bool {
	return len(s) >= len(suffix) && s[len(s)-len(suffix):] == suffix
}
