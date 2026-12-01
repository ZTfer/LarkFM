package ui

import (
	"fmt"
	"path/filepath"
	"testing"
	"time"

	"github.com/egoist/mygo/ui"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/app"
	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/core"
	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/feeds"
	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/persistence"
	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/playback"
)

func TestShellShowsReadyState(t *testing.T) {
	path := filepath.Join(t.TempDir(), "library.sqlite")
	services := app.NewServices(app.WithStorePath(path), app.WithEngine(playback.NewFakeEngine()))
	defer services.Close()
	services.Bootstrap()

	shell := NewShell(services)
	tt := ui.NewTester(shell.view, 960, 720)
	if !tt.HasText("LarkFM") {
		t.Fatalf("missing brand, got %q", tt.Texts())
	}
	if !tt.HasText("Linux · MyGo · L6") {
		t.Fatalf("missing stage, got %q", tt.Texts())
	}
	if !tt.HasText("Player") && !tt.HasText("播放器") {
		t.Fatalf("missing player, got %q", tt.Texts())
	}
}

func TestShellRetryAfterFailure(t *testing.T) {
	path := filepath.Join(t.TempDir(), "library.sqlite")
	fail := true
	services := app.NewServices(
		app.WithStorePath(path),
		app.WithEngine(playback.NewFakeEngine()),
		app.WithStoreOpener(func(p string) (*persistence.Store, error) {
			if fail {
				return nil, fmt.Errorf("simulated failure")
			}
			return persistence.Open(p)
		}),
	)
	defer services.Close()
	services.Bootstrap()

	shell := NewShell(services)
	tt := ui.NewTester(shell.view, 960, 720)
	if !tt.HasText("Cannot open local library") && !tt.HasText("无法打开本地资料库") {
		t.Fatalf("missing unavailable, got %q", tt.Texts())
	}
	fail = false
	if err := tt.Click("Retry"); err != nil {
		if err2 := tt.Click("重试"); err2 != nil {
			t.Fatal(err)
		}
	}
	deadline := time.Now().Add(2 * time.Second)
	for services.Phase() != app.PhaseReady && time.Now().Before(deadline) {
		time.Sleep(time.Millisecond)
	}
	if services.Phase() != app.PhaseReady {
		t.Fatalf("phase %s err %s", services.Phase(), services.LastError())
	}
}

func TestShellConfirmSubscribeFromParsedFixture(t *testing.T) {
	path := filepath.Join(t.TempDir(), "library.sqlite")
	services := app.NewServices(app.WithStorePath(path), app.WithEngine(playback.NewFakeEngine()))
	defer services.Close()
	services.Bootstrap()

	data := []byte(`<?xml version="1.0"?><rss version="2.0"><channel><title>UI Show</title><description>d</description>
<item><title>Ep</title><guid>g1</guid><enclosure url="https://cdn.example.com/a.mp3" type="audio/mpeg"/></item>
</channel></rss>`)
	parsed, err := feeds.ParseRSS(data, time.Now().UTC())
	if err != nil {
		t.Fatal(err)
	}
	canonical := "https://example.com/ui-feed.xml"
	preview := core.FeedPreview{
		FeedURL:      canonical,
		CanonicalURL: canonical,
		FeedKey:      core.FeedKeyFromCanonical(canonical),
		Parsed:       parsed,
	}
	if _, err := services.ConfirmPreview(preview); err != nil {
		t.Fatal(err)
	}
	shell := NewShell(services)
	tt := ui.NewTester(shell.view, 960, 720)
	if !tt.HasText("UI Show") {
		t.Fatalf("missing subscription title, got %q", tt.Texts())
	}
}
