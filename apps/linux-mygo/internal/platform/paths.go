package platform

import (
	"os"
	"path/filepath"
	"runtime"
)

const (
	appSupportName   = "LarkFM"
	libraryFile      = "library.sqlite"
	playbackCacheDir = "playback-cache"
	audioDirName     = "audio"
)

// DataDir returns the per-user application data directory for LarkFM.
// Linux: $XDG_DATA_HOME/LarkFM or ~/.local/share/LarkFM
// macOS (dev): ~/Library/Application Support/LarkFM
// Other: OS user config dir / LarkFM
// Override: LARKFM_DATA_DIR (tests / portable installs).
func DataDir() (string, error) {
	return dataDir(runtime.GOOS, os.Getenv, os.UserHomeDir, os.UserConfigDir)
}

func dataDir(
	goos string,
	getenv func(string) string,
	userHomeDir func() (string, error),
	userConfigDir func() (string, error),
) (string, error) {
	if override := getenv("LARKFM_DATA_DIR"); override != "" {
		return override, nil
	}
	switch goos {
	case "linux":
		if xdg := getenv("XDG_DATA_HOME"); xdg != "" {
			return filepath.Join(xdg, appSupportName), nil
		}
		home, err := userHomeDir()
		if err != nil {
			return "", err
		}
		return filepath.Join(home, ".local", "share", appSupportName), nil
	case "darwin":
		home, err := userHomeDir()
		if err != nil {
			return "", err
		}
		return filepath.Join(home, "Library", "Application Support", appSupportName), nil
	default:
		base, err := userConfigDir()
		if err != nil {
			return "", err
		}
		return filepath.Join(base, appSupportName), nil
	}
}

// LibraryDBPath is the default on-disk SQLite library path.
func LibraryDBPath() (string, error) {
	dir, err := DataDir()
	if err != nil {
		return "", err
	}
	return filepath.Join(dir, libraryFile), nil
}

// PlaybackCacheDir is where completed HTTP enclosures are kept for replay.
func PlaybackCacheDir() (string, error) {
	dir, err := DataDir()
	if err != nil {
		return "", err
	}
	return filepath.Join(dir, playbackCacheDir), nil
}

// AudioDir is the managed offline download directory (relative paths resolve here).
func AudioDir() (string, error) {
	dir, err := DataDir()
	if err != nil {
		return "", err
	}
	return filepath.Join(dir, audioDirName), nil
}
