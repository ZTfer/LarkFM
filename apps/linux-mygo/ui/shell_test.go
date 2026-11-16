package ui

import (
	"testing"

	"github.com/egoist/mygo/ui"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/app"
)

func TestShellShowsBrandAndStage(t *testing.T) {
	shell := NewShell(app.NewServices())
	tt := ui.NewTester(shell.view, 960, 640)
	if !tt.HasText("LarkFM") {
		t.Fatalf("missing brand text, got %q", tt.Texts())
	}
	if !tt.HasText("Linux · MyGo · L0") {
		t.Fatalf("missing stage text, got %q", tt.Texts())
	}
}
