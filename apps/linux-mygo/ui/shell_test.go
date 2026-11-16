package ui

import (
	"fmt"
	"path/filepath"
	"testing"

	"github.com/egoist/mygo/ui"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/app"
	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/persistence"
)

func TestShellShowsReadyState(t *testing.T) {
	path := filepath.Join(t.TempDir(), "library.sqlite")
	services := app.NewServices(app.WithStorePath(path))
	defer services.Close()
	services.Bootstrap()

	shell := NewShell(services)
	tt := ui.NewTester(shell.view, 960, 640)
	if !tt.HasText("LarkFM") {
		t.Fatalf("missing brand, got %q", tt.Texts())
	}
	if !tt.HasText("Linux · MyGo · L1") {
		t.Fatalf("missing stage, got %q", tt.Texts())
	}
	if !tt.HasText("本地资料库已就绪") {
		t.Fatalf("missing ready, got %q", tt.Texts())
	}
}

func TestShellRetryAfterFailure(t *testing.T) {
	path := filepath.Join(t.TempDir(), "library.sqlite")
	fail := true
	services := app.NewServices(
		app.WithStorePath(path),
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
	tt := ui.NewTester(shell.view, 960, 640)
	if !tt.HasText("无法打开本地资料库") {
		t.Fatalf("missing unavailable, got %q", tt.Texts())
	}
	fail = false
	if err := tt.Click("重试"); err != nil {
		t.Fatal(err)
	}
	if services.Phase() != app.PhaseReady {
		t.Fatalf("phase %s err %s", services.Phase(), services.LastError())
	}
	if !tt.HasText("本地资料库已就绪") {
		t.Fatalf("missing ready after retry, got %q", tt.Texts())
	}
}
