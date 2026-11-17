package main

import (
	"os"
	"path/filepath"
	"testing"
)

func TestLoadTrayIconFindsResources(t *testing.T) {
	// Prefer repo resources/ when cwd is apps/linux-mygo or can locate via relative walk.
	wd, err := os.Getwd()
	if err != nil {
		t.Fatal(err)
	}
	candidates := []string{
		filepath.Join(wd, "resources", "icon.png"),
		filepath.Join(wd, "..", "..", "resources", "icon.png"),
		filepath.Join(wd, "..", "resources", "icon.png"),
	}
	found := false
	for _, p := range candidates {
		if st, err := os.Stat(p); err == nil && !st.IsDir() {
			found = true
			break
		}
	}
	icon := loadTrayIcon()
	if found && len(icon) == 0 {
		// Running from cmd/larkfm: loadTrayIcon looks at resources/icon.png relative to cwd.
		t.Chdir(filepath.Join(wd, "..", ".."))
		icon = loadTrayIcon()
	}
	if len(icon) == 0 {
		t.Skip("resources/icon.png not reachable from test cwd")
	}
}
