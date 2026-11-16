// Package ui contains MyGo native views. Views may call internal/app and
// internal/core, but must not import persistence drivers or network
// clients directly.
package ui

import (
	"fmt"

	"github.com/egoist/mygo/ui"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/app"
)

// Shell is the root window content: brand, stage, library status / recovery.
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

		switch s.services.Phase() {
		case app.PhaseIdle, app.PhaseLoading:
			ui.Text(c, "正在打开本地资料库…").TextColor(t.TextMuted)
		case app.PhaseUnavailable:
			ui.Text(c, "无法打开本地资料库").Bold()
			ui.Text(c, s.services.LastError()).TextColor(t.TextMuted)
			ui.Text(c, "不会自动删除数据库。修复权限或磁盘问题后重试。").
				TextColor(t.TextMuted)
			if ui.PrimaryButton(c, "重试").Clicked() {
				s.services.Retry()
			}
		case app.PhaseReady:
			ui.Text(c, "本地资料库已就绪").TextColor(t.TextMuted)
			ui.Textf(c, "订阅数：%d", s.services.SubscriptionCount()).
				TextColor(t.TextMuted)
			ui.Text(c, "Feed / 播放 / 下载将按 L2–L5 接入。").
				TextColor(t.TextMuted)
		}
	})
}
