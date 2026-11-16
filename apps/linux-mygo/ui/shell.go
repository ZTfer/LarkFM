// Package ui contains MyGo native views. Views may call internal/app and
// internal/core, but must not import persistence drivers or network
// clients directly.
package ui

import (
	"fmt"

	"github.com/egoist/mygo/ui"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/app"
)

// Shell is the root window content for L0: brand + stage, no product flows yet.
type Shell struct {
	services *app.Services
}

// NewShell wires the root view to process services.
func NewShell(services *app.Services) *Shell {
	if services == nil {
		services = app.NewServices()
	}
	return &Shell{services: services}
}

// Content returns the MyGo content for the main window.
func (s *Shell) Content() *ui.Content {
	return ui.View(s.view)
}

func (s *Shell) view(c *ui.Context) {
	t := c.Theme()
	ui.Column(c).Fill().Center().Gap(12).Padding(32).Children(func() {
		ui.Text(c, "LarkFM").FontSize(32).Bold()
		ui.Text(c, fmt.Sprintf("Linux · MyGo · %s", s.services.StageLabel())).
			TextColor(t.TextMuted)
		ui.Text(c, "工程壳已就绪。Feed / 播放 / 下载将按 L1–L5 接入。").
			TextColor(t.TextMuted)
	})
}
