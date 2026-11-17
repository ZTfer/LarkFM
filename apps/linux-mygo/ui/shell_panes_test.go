package ui

import (
	"path/filepath"
	"testing"
	"time"

	"github.com/egoist/mygo/ui"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/app"
	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/core"
	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/feeds"
	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/playback"
)

func TestShellNavigatePanesAndSearch(t *testing.T) {
	path := filepath.Join(t.TempDir(), "library.sqlite")
	services := app.NewServices(app.WithStorePath(path), app.WithEngine(playback.NewFakeEngine()))
	defer services.Close()
	services.Bootstrap()

	data := []byte(`<?xml version="1.0"?><rss version="2.0"><channel><title>Pane Show</title>
<item><title>Searchable Ep</title><guid>g1</guid><enclosure url="https://cdn.example.com/a.mp3" type="audio/mpeg"/></item>
</channel></rss>`)
	parsed, err := feeds.ParseRSS(data, time.Now().UTC())
	if err != nil {
		t.Fatal(err)
	}
	canonical := "https://example.com/pane-feed.xml"
	if _, err := services.ConfirmPreview(core.FeedPreview{
		FeedURL: canonical, CanonicalURL: canonical,
		FeedKey: core.FeedKeyFromCanonical(canonical), Parsed: parsed,
	}); err != nil {
		t.Fatal(err)
	}

	shell := NewShell(services)
	tt := ui.NewTester(shell.view, 960, 720)

	clicks := []string{"Queue", "队列", "Favorites", "收藏", "History", "历史", "Search", "搜索", "Downloads", "下载", "Settings", "设置", "Library", "资料库"}
	for _, label := range clicks {
		_ = tt.Click(label)
	}
	shell.pane = paneSearch
	shell.searchQuery = "Searchable"
	tt2 := ui.NewTester(shell.view, 960, 720)
	if !tt2.HasText("Search") && !tt2.HasText("搜索") {
		t.Fatalf("search pane texts %q", tt2.Texts())
	}
	shell.pane = paneSettings
	tt3 := ui.NewTester(shell.view, 960, 720)
	if !tt3.HasText("Settings") && !tt3.HasText("设置") && !tt3.HasText("Supabase") {
		t.Fatalf("settings texts %q", tt3.Texts())
	}
}

func TestShellContentNonNil(t *testing.T) {
	services := app.NewServices(
		app.WithStorePath(filepath.Join(t.TempDir(), "library.sqlite")),
		app.WithEngine(playback.NewFakeEngine()),
	)
	defer services.Close()
	services.Bootstrap()
	shell := NewShell(services)
	if shell.Content() == nil {
		t.Fatal("nil content")
	}
}
