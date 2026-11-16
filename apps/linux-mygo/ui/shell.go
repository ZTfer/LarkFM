// Package ui contains MyGo native views. Views may call internal/app and
// internal/core, but must not import persistence drivers or network
// clients directly.
package ui

import (
	"context"
	"fmt"
	"time"

	"github.com/egoist/mygo/ui"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/app"
	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/core"
)

// Shell is the root window content: library, add preview, list, and player bar.
type Shell struct {
	services *app.Services

	urlInput  string
	busy      bool
	statusMsg string
	preview   *core.FeedPreview
	selected  *core.FeedKey
	episodes  []core.EpisodeSnapshot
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
	if ctrl := s.services.Playback(); ctrl != nil && ctrl.Status() == core.PlaybackPlaying {
		ctrl.Tick()
		// Keep the player bar position live while playing.
		c.After(time.Second)
	}

	ui.Column(c).Fill().Gap(16).Padding(24).Children(func() {
		ui.Text(c, "LarkFM").FontSize(28).Bold()
		ui.Text(c, fmt.Sprintf("Linux · MyGo · %s", s.services.StageLabel())).
			TextColor(t.TextMuted)

		switch s.services.Phase() {
		case app.PhaseIdle, app.PhaseLoading:
			ui.Text(c, "正在打开本地资料库…").TextColor(t.TextMuted)
		case app.PhaseUnavailable:
			ui.Text(c, "无法打开本地资料库").Bold()
			ui.Text(c, s.services.LastError()).TextColor(t.TextMuted)
			if ui.PrimaryButton(c, "重试").Clicked() {
				s.services.Retry()
			}
		case app.PhaseReady:
			s.readyBody(c, t)
			s.playerBar(c, t)
		}
	})
}

func (s *Shell) readyBody(c *ui.Context, t *ui.Theme) {
	ui.Text(c, fmt.Sprintf("订阅数：%d", s.services.SubscriptionCount())).TextColor(t.TextMuted)

	ui.Column(c).Gap(8).Children(func() {
		ui.Text(c, "添加 RSS").Bold()
		ui.TextInput(c, &s.urlInput).Placeholder("https://example.com/feed.xml").Label("Feed URL").Width(480)
		ui.Row(c).Gap(8).Children(func() {
			if ui.PrimaryButton(c, "预览").Disabled(s.busy || s.urlInput == "").Clicked() {
				s.startPreview()
			}
			if s.preview != nil {
				if ui.Button(c, "确认订阅").Disabled(s.busy || s.preview.AlreadySubscribed).Clicked() {
					s.confirmPreview()
				}
				if ui.Button(c, "取消预览").Clicked() {
					s.preview = nil
					s.statusMsg = ""
				}
			}
		})
		if s.statusMsg != "" {
			ui.Text(c, s.statusMsg).TextColor(t.TextMuted)
		}
		if s.preview != nil {
			p := s.preview
			ui.Text(c, fmt.Sprintf("预览：%s（%d 集，跳过 %d）", p.Parsed.Title, len(p.Parsed.Episodes), p.Parsed.SkippedCount))
			if p.AlreadySubscribed {
				ui.Text(c, "已订阅").TextColor(t.TextMuted)
			}
		}
	})

	ui.Column(c).Gap(8).Fill().Children(func() {
		ui.Text(c, "订阅列表").Bold()
		list, err := s.services.ListActiveSubscriptions()
		if err != nil {
			ui.Text(c, err.Error()).TextColor(t.TextMuted)
			return
		}
		if len(list) == 0 {
			ui.Text(c, "暂无订阅").TextColor(t.TextMuted)
			return
		}
		for i := range list {
			sub := list[i]
			title := sub.FeedKey.Raw[:8]
			if sub.Feed != nil && sub.Feed.Title != "" {
				title = sub.Feed.Title
			}
			ui.Row(c).Gap(8).AlignItems(ui.Center).Children(func() {
				ui.Text(c, title).Width(240)
				if ui.Button(c, "打开").Clicked() {
					s.openSubscription(sub.FeedKey)
				}
				if ui.Button(c, "刷新").Disabled(s.busy).Clicked() {
					s.refreshSubscription(sub.FeedKey)
				}
				if ui.Button(c, "取消订阅").Clicked() {
					_ = s.services.CancelFeed(sub.FeedKey)
					if s.selected != nil && *s.selected == sub.FeedKey {
						s.selected = nil
						s.episodes = nil
					}
				}
				if ui.Button(c, "删除").Clicked() {
					_ = s.services.DeleteFeed(sub.FeedKey)
					if s.selected != nil && *s.selected == sub.FeedKey {
						s.selected = nil
						s.episodes = nil
					}
				}
			})
		}
	})

	if s.selected != nil {
		ui.Column(c).Gap(6).Children(func() {
			ui.Text(c, "剧集").Bold()
			if len(s.episodes) == 0 {
				ui.Text(c, "无剧集").TextColor(t.TextMuted)
			}
			for i := range s.episodes {
				ep := s.episodes[i]
				ui.Row(c).Gap(8).AlignItems(ui.Center).Children(func() {
					ui.Text(c, ep.Title).Width(360)
					if ui.PrimaryButton(c, "播放").Disabled(s.busy || ep.EnclosureURL == nil).Clicked() {
						s.playEpisode(ep)
					}
				})
			}
		})
	}
}

func (s *Shell) playerBar(c *ui.Context, t *ui.Theme) {
	ctrl := s.services.Playback()
	if ctrl == nil {
		return
	}
	ui.Column(c).Gap(6).Children(func() {
		ui.Text(c, "播放器").Bold()
		cur := ctrl.Current()
		if cur == nil {
			ui.Text(c, "未在播放").TextColor(t.TextMuted)
			return
		}
		ui.Text(c, cur.Title)
		ui.Text(c, fmt.Sprintf("%s · %s / %s", ctrl.Status(), formatMs(ctrl.PositionMs()), formatMs(ctrl.DurationMs()))).
			TextColor(t.TextMuted)
		if err := ctrl.LastError(); err != "" {
			ui.Text(c, err).TextColor(t.TextMuted)
		}
		ui.Row(c).Gap(8).Children(func() {
			if ctrl.Status() == core.PlaybackPlaying {
				if ui.PrimaryButton(c, "暂停").Clicked() {
					_ = s.services.PausePlayback()
				}
			} else {
				if ui.PrimaryButton(c, "继续").Disabled(s.busy).Clicked() {
					s.playIdentity(*cur)
				}
			}
			if ui.Button(c, "+15s").Clicked() {
				_ = ctrl.SeekMs(ctrl.PositionMs() + 15_000)
			}
			if ui.Button(c, "-15s").Clicked() {
				pos := ctrl.PositionMs() - 15_000
				if pos < 0 {
					pos = 0
				}
				_ = ctrl.SeekMs(pos)
			}
		})
	})
}

func (s *Shell) startPreview() {
	url := s.urlInput
	s.busy = true
	s.statusMsg = "正在预览…"
	s.preview = nil
	go func() {
		preview, err := s.services.PreviewFeed(context.Background(), url)
		s.services.RunOnUI(func() {
			s.busy = false
			if err != nil {
				s.statusMsg = err.Error()
				s.preview = nil
				return
			}
			s.preview = &preview
			s.statusMsg = "预览就绪（确认前不会写入订阅）"
		})
	}()
}

func (s *Shell) confirmPreview() {
	if s.preview == nil {
		return
	}
	preview := *s.preview
	s.busy = true
	go func() {
		_, err := s.services.ConfirmPreview(preview)
		s.services.RunOnUI(func() {
			s.busy = false
			if err != nil {
				s.statusMsg = err.Error()
				return
			}
			s.preview = nil
			s.statusMsg = "已订阅"
			s.urlInput = ""
		})
	}()
}

func (s *Shell) refreshSubscription(key core.FeedKey) {
	s.busy = true
	s.statusMsg = "正在刷新…"
	go func() {
		err := s.services.RefreshFeed(context.Background(), key)
		s.services.RunOnUI(func() {
			s.busy = false
			if err != nil {
				s.statusMsg = err.Error()
				return
			}
			s.statusMsg = "刷新完成"
			if s.selected != nil && *s.selected == key {
				s.openSubscription(key)
			}
		})
	}()
}

func (s *Shell) openSubscription(key core.FeedKey) {
	repo := s.services.Subscriptions()
	if repo == nil {
		return
	}
	eps, err := repo.ListEpisodes(key, 50, 0)
	if err != nil {
		s.statusMsg = err.Error()
		return
	}
	k := key
	s.selected = &k
	s.episodes = eps
}

func (s *Shell) playEpisode(ep core.EpisodeSnapshot) {
	if ep.EnclosureURL == nil {
		return
	}
	identity := core.EpisodePlaybackIdentity{
		FeedKey:      ep.FeedKey,
		EpisodeKey:   ep.EpisodeKey,
		Title:        ep.Title,
		EnclosureURL: *ep.EnclosureURL,
		DurationMs:   ep.DurationMs,
	}
	s.playIdentity(identity)
}

func (s *Shell) playIdentity(ep core.EpisodePlaybackIdentity) {
	s.busy = true
	s.statusMsg = "正在加载音频…"
	go func() {
		err := s.services.PlayEpisode(ep)
		s.services.RunOnUI(func() {
			s.busy = false
			if err != nil {
				s.statusMsg = err.Error()
				return
			}
			s.statusMsg = "正在播放"
		})
	}()
}

func formatMs(ms int) string {
	if ms < 0 {
		ms = 0
	}
	sec := ms / 1000
	m := sec / 60
	s := sec % 60
	return fmt.Sprintf("%d:%02d", m, s)
}
