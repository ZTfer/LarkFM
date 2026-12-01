// Package ui contains MyGo native views. Views may call internal/app and
// internal/core, but must not import persistence drivers or network
// clients directly.
package ui

import (
	"context"
	"fmt"
	"io"
	"net/http"
	"time"

	"github.com/egoist/mygo"
	"github.com/egoist/mygo/ui"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/app"
	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/core"
	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/i18n"
	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/netpolicy"
)

type shellPane string

const (
	paneLibrary   shellPane = "library"
	paneQueue     shellPane = "queue"
	paneFavorites shellPane = "favorites"
	paneHistory   shellPane = "history"
	paneSearch    shellPane = "search"
	paneDownloads shellPane = "downloads"
	paneSettings  shellPane = "settings"
)

// Shell is the root window content: library, add preview, list, and player bar.
type Shell struct {
	services *app.Services

	urlInput        string
	busy            bool
	accountBusy     bool
	statusMsg       string
	preview         *core.FeedPreview
	selected        *core.FeedKey
	episodes        []core.EpisodeSnapshot
	pane            shellPane
	nowPlayingBound bool
	prefsLoaded     bool
	continuousPlay  bool
	sleepMode       core.SleepTimerMode
	searchQuery     string
	searchResult    core.SearchResult
	keepNewestN     int
	authEmail       string
	authPassword    string
}

// NewShell wires the root view to process services.
func NewShell(services *app.Services) *Shell {
	if services == nil {
		services = app.NewServices()
	}
	return &Shell{
		services:       services,
		pane:           paneLibrary,
		continuousPlay: true,
		sleepMode:      core.SleepOff,
		keepNewestN:    3,
	}
}

// Content returns the MyGo content for the main window.
func (s *Shell) Content() *ui.Content {
	return ui.View(s.view)
}

func (s *Shell) view(c *ui.Context) {
	t := c.Theme()
	s.bindNowPlayingOnce()
	if s.services.Phase() == app.PhaseReady {
		if !s.prefsLoaded {
			s.syncPlaybackPrefs()
			s.prefsLoaded = true
		}
	} else {
		s.prefsLoaded = false
	}

	if ctrl := s.services.Playback(); ctrl != nil && ctrl.Status() == core.PlaybackPlaying {
		ctrl.Tick()
		c.After(time.Second)
	}

	c.OnShortcut(0, ui.KeySpace, func() {
		s.togglePlayPause()
	})

	ui.Column(c).Fill().Gap(16).Padding(24).Children(func() {
		ui.Text(c, "LarkFM").FontSize(28).Bold()
		ui.Text(c, fmt.Sprintf("Linux · MyGo · %s", s.services.StageLabel())).
			TextColor(t.TextMuted)

		switch s.services.Phase() {
		case app.PhaseIdle, app.PhaseLoading:
			ui.Text(c, i18n.T("phase.opening")).TextColor(t.TextMuted)
		case app.PhaseUnavailable:
			ui.Text(c, i18n.T("phase.unavailable")).Bold()
			ui.Text(c, s.services.LastError()).TextColor(t.TextMuted)
			if ui.PrimaryButton(c, i18n.T("phase.retry")).Disabled(s.busy).Clicked() {
				s.busy = true
				go func() {
					s.services.Retry()
					s.services.RunOnUI(func() { s.busy = false })
				}()
			}
		case app.PhaseReady:
			s.readyBody(c, t)
			s.playerBar(c, t)
		}
	})
}

func (s *Shell) readyBody(c *ui.Context, t *ui.Theme) {
	ui.Row(c).Gap(8).Children(func() {
		s.paneButton(c, i18n.T("nav.library"), paneLibrary)
		s.paneButton(c, i18n.T("nav.search"), paneSearch)
		s.paneButton(c, i18n.T("nav.downloads"), paneDownloads)
		s.paneButton(c, i18n.T("nav.queue"), paneQueue)
		s.paneButton(c, i18n.T("nav.favorites"), paneFavorites)
		s.paneButton(c, i18n.T("nav.history"), paneHistory)
		s.paneButton(c, i18n.T("nav.settings"), paneSettings)
	})

	switch s.pane {
	case paneQueue:
		s.queuePane(c, t)
	case paneFavorites:
		s.favoritesPane(c, t)
	case paneHistory:
		s.historyPane(c, t)
	case paneSearch:
		s.searchPane(c, t)
	case paneDownloads:
		s.downloadsPane(c, t)
	case paneSettings:
		s.settingsPane(c, t)
	default:
		s.libraryPane(c, t)
	}
}

func (s *Shell) paneButton(c *ui.Context, label string, pane shellPane) {
	var clicked bool
	if s.pane == pane {
		clicked = ui.PrimaryButton(c, label).Clicked()
	} else {
		clicked = ui.Button(c, label).Clicked()
	}
	if clicked {
		s.pane = pane
	}
}

func (s *Shell) libraryPane(c *ui.Context, t *ui.Theme) {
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
				if ui.Button(c, "删除").Disabled(s.busy).Clicked() {
					s.deleteSubscription(sub.FeedKey)
				}
			})
		}
	})

	if s.selected != nil {
		ui.Column(c).Gap(6).Children(func() {
			ui.Text(c, "剧集").Bold()
			s.autoDownloadControls(c, t, *s.selected)
			ui.Row(c).Gap(8).Children(func() {
				if ui.Button(c, "批量下载未下集").Disabled(s.busy).Clicked() {
					result, err := s.services.EnqueueUndownloadedBatches(*s.selected)
					if err != nil {
						s.statusMsg = err.Error()
					} else {
						s.statusMsg = fmt.Sprintf("批量下载：新增 %d，已有 %d，失败 %d",
							result.Added, result.AlreadyPresent, result.Failed)
					}
				}
				if ui.Button(c, "清理本播客下载").Clicked() {
					s.runCleanup(core.CleanupScope{Kind: core.CleanupPodcast, FeedKey: *s.selected})
				}
				if ui.Button(c, fmt.Sprintf("保留最新 %d", s.keepNewestN)).Clicked() {
					s.runCleanup(core.CleanupScope{
						Kind:      core.CleanupKeepNewest,
						FeedKey:   *s.selected,
						KeepCount: s.keepNewestN,
					})
				}
			})
			if len(s.episodes) == 0 {
				ui.Text(c, "无剧集").TextColor(t.TextMuted)
			}
			for i := range s.episodes {
				ep := s.episodes[i]
				ui.Row(c).Gap(8).AlignItems(ui.Center).Children(func() {
					ui.Text(c, ep.Title).Width(280)
					if ui.PrimaryButton(c, "播放").Disabled(s.busy || ep.EnclosureURL == nil).Clicked() {
						s.playEpisode(ep)
					}
					if ui.Button(c, "下一首").Disabled(ep.EnclosureURL == nil).Clicked() {
						_, _ = s.services.PlayNext(ep)
						s.statusMsg = "已加入下一首"
					}
					if ui.Button(c, "队尾").Disabled(ep.EnclosureURL == nil).Clicked() {
						_, _ = s.services.AddToEnd(ep)
						s.statusMsg = "已加入队尾"
					}
					if ui.Button(c, "收藏").Clicked() {
						_ = s.services.ToggleFavorite(ep)
					}
					s.episodeDownloadButtons(c, ep)
				})
			}
		})
	}
}

func (s *Shell) deleteSubscription(feedKey core.FeedKey) {
	s.busy = true
	go func() {
		err := s.services.DeleteFeed(feedKey)
		s.services.RunOnUI(func() {
			s.busy = false
			if err != nil {
				s.statusMsg = err.Error()
				return
			}
			if s.selected != nil && *s.selected == feedKey {
				s.selected = nil
				s.episodes = nil
			}
		})
	}()
}

func (s *Shell) autoDownloadControls(c *ui.Context, t *ui.Theme, feedKey core.FeedKey) {
	repo := s.services.Subscriptions()
	if repo == nil {
		return
	}
	sub, err := repo.FetchSubscription(feedKey)
	if err != nil || sub == nil {
		return
	}
	ui.Row(c).Gap(8).AlignItems(ui.Center).Children(func() {
		enabled := sub.AutoDownloadEnabled
		box := ui.Checkbox(c, &enabled, "自动下载新集")
		if box.Changed() {
			_, _ = s.services.UpdateAutoDownload(feedKey, enabled, sub.AutoDownloadLimit)
		}
		ui.Text(c, "上限").TextColor(t.TextMuted)
		for _, lim := range []core.AutoDownloadLimit{core.AutoDownloadOne, core.AutoDownloadThree, core.AutoDownloadFive} {
			label := fmt.Sprintf("%d", int(lim))
			var clicked bool
			if sub.AutoDownloadLimit == lim {
				clicked = ui.PrimaryButton(c, label).Clicked()
			} else {
				clicked = ui.Button(c, label).Clicked()
			}
			if clicked {
				_, _ = s.services.UpdateAutoDownload(feedKey, sub.AutoDownloadEnabled, lim)
			}
		}
	})
}

func (s *Shell) episodeDownloadButtons(c *ui.Context, ep core.EpisodeSnapshot) {
	coord := s.services.Downloads()
	if coord == nil {
		return
	}
	if path, _ := coord.LocalAbsolutePath(ep.FeedKey, ep.EpisodeKey); path != "" {
		ui.Text(c, "已下载")
		if ui.Button(c, "删文件").Clicked() {
			s.runCleanup(core.CleanupScope{
				Kind:       core.CleanupEpisode,
				FeedKey:    ep.FeedKey,
				EpisodeKey: ep.EpisodeKey,
			})
		}
		return
	}
	job := s.findJob(ep.FeedKey, ep.EpisodeKey)
	if job != nil {
		switch job.Status {
		case core.DownloadDownloading, core.DownloadPending:
			ui.Text(c, fmt.Sprintf("%.0f%%", job.Progress*100))
			if ui.Button(c, "暂停").Clicked() {
				coord.Pause(ep.FeedKey, ep.EpisodeKey)
			}
			if ui.Button(c, "取消").Clicked() {
				_ = coord.Cancel(ep.FeedKey, ep.EpisodeKey)
			}
		case core.DownloadPaused, core.DownloadFailed:
			if ui.Button(c, "恢复").Clicked() {
				_ = coord.Resume(ep.FeedKey, ep.EpisodeKey)
			}
			if ui.Button(c, "取消").Clicked() {
				_ = coord.Cancel(ep.FeedKey, ep.EpisodeKey)
			}
		default:
			if ui.Button(c, "下载").Disabled(ep.EnclosureURL == nil).Clicked() {
				ok, err := s.services.EnqueueDownload(ep)
				if err != nil {
					s.statusMsg = err.Error()
				} else if ok {
					s.statusMsg = "已加入下载"
				} else {
					s.statusMsg = "已有任务或文件"
				}
			}
		}
		return
	}
	if ui.Button(c, "下载").Disabled(ep.EnclosureURL == nil).Clicked() {
		ok, err := s.services.EnqueueDownload(ep)
		if err != nil {
			s.statusMsg = err.Error()
		} else if ok {
			s.statusMsg = "已加入下载"
		} else {
			s.statusMsg = "已有任务或文件"
		}
	}
}

func (s *Shell) findJob(feedKey core.FeedKey, episodeKey core.EpisodeKey) *core.DownloadJobSnapshot {
	coord := s.services.Downloads()
	if coord == nil {
		return nil
	}
	key := feedKey.Raw + "|" + episodeKey.Raw
	for _, j := range coord.Jobs() {
		if j.CompositeKey() == key {
			cp := j
			return &cp
		}
	}
	return nil
}

func (s *Shell) searchPane(c *ui.Context, t *ui.Theme) {
	ui.Text(c, "本地搜索").Bold()
	ui.TextInput(c, &s.searchQuery).Placeholder("播客或剧集标题").Label("关键词").Width(360)
	ui.Row(c).Gap(8).Children(func() {
		if ui.PrimaryButton(c, "搜索").Disabled(s.searchQuery == "").Clicked() {
			res, err := s.services.Search(s.searchQuery)
			if err != nil {
				s.statusMsg = err.Error()
				return
			}
			s.searchResult = res
			s.statusMsg = fmt.Sprintf("播客 %d · 剧集 %d", len(res.Podcasts), len(res.Episodes))
		}
	})
	if len(s.searchResult.Podcasts) > 0 {
		ui.Text(c, "播客").Bold()
		for i := range s.searchResult.Podcasts {
			hit := s.searchResult.Podcasts[i]
			ui.Row(c).Gap(8).AlignItems(ui.Center).Children(func() {
				ui.Text(c, hit.Title).Width(320)
				if ui.Button(c, "打开").Clicked() {
					s.pane = paneLibrary
					s.openSubscription(hit.FeedKey)
				}
			})
		}
	}
	if len(s.searchResult.Episodes) > 0 {
		ui.Text(c, "剧集").Bold()
		for i := range s.searchResult.Episodes {
			hit := s.searchResult.Episodes[i]
			ui.Row(c).Gap(8).AlignItems(ui.Center).Children(func() {
				title := hit.Title
				if hit.Subtitle != nil {
					title = fmt.Sprintf("%s · %s", hit.Title, *hit.Subtitle)
				}
				ui.Text(c, title).Width(360)
				if ui.PrimaryButton(c, "播放").Disabled(hit.EnclosureURL == nil || hit.EpisodeKey == nil).Clicked() {
					s.playEpisode(core.EpisodeSnapshot{
						FeedKey:      hit.FeedKey,
						EpisodeKey:   *hit.EpisodeKey,
						Title:        hit.Title,
						EnclosureURL: hit.EnclosureURL,
						DurationMs:   hit.DurationMs,
					})
				}
			})
		}
	}
	if s.searchQuery != "" && len(s.searchResult.Podcasts) == 0 && len(s.searchResult.Episodes) == 0 {
		ui.Text(c, "无匹配结果").TextColor(t.TextMuted)
	}
}

func (s *Shell) downloadsPane(c *ui.Context, t *ui.Theme) {
	ui.Text(c, "下载队列").Bold()
	coord := s.services.Downloads()
	if coord == nil {
		ui.Text(c, "库未就绪").TextColor(t.TextMuted)
		return
	}
	ui.Row(c).Gap(8).Children(func() {
		if ui.Button(c, "清理已听下载").Clicked() {
			s.runCleanup(core.CleanupScope{Kind: core.CleanupGlobalPlayedDownloads})
		}
	})
	jobs := coord.Jobs()
	if len(jobs) == 0 {
		ui.Text(c, "暂无进行中的任务").TextColor(t.TextMuted)
	}
	for i := range jobs {
		job := jobs[i]
		ui.Row(c).Gap(8).AlignItems(ui.Center).Children(func() {
			ui.Text(c, fmt.Sprintf("%s · %s · %.0f%%", job.Title, job.Status, job.Progress*100)).Width(360)
			switch job.Status {
			case core.DownloadDownloading, core.DownloadPending:
				if ui.Button(c, "暂停").Clicked() {
					coord.Pause(job.FeedKey, job.EpisodeKey)
				}
			case core.DownloadPaused, core.DownloadFailed:
				if ui.Button(c, "恢复").Clicked() {
					_ = coord.Resume(job.FeedKey, job.EpisodeKey)
				}
			}
			if ui.Button(c, "取消").Clicked() {
				_ = coord.Cancel(job.FeedKey, job.EpisodeKey)
			}
		})
	}
	assets := coord.Assets()
	valid := 0
	for _, a := range assets {
		if a.IsValid {
			valid++
		}
	}
	ui.Text(c, fmt.Sprintf("已完成文件：%d", valid)).TextColor(t.TextMuted)
	for i := range assets {
		a := assets[i]
		if !a.IsValid {
			continue
		}
		ui.Row(c).Gap(8).AlignItems(ui.Center).Children(func() {
			ui.Text(c, a.Title).Width(320)
			if ui.Button(c, "删除").Clicked() {
				s.runCleanup(core.CleanupScope{
					Kind:       core.CleanupEpisode,
					FeedKey:    a.FeedKey,
					EpisodeKey: a.EpisodeKey,
				})
			}
		})
	}
}

func (s *Shell) runCleanup(scope core.CleanupScope) {
	cleanup := s.services.Cleanup()
	if cleanup == nil {
		s.statusMsg = "清理服务未就绪"
		return
	}
	est, err := cleanup.Estimate(scope)
	if err != nil {
		s.statusMsg = err.Error()
		return
	}
	report, err := cleanup.Perform(scope)
	if err != nil {
		s.statusMsg = err.Error()
		return
	}
	s.statusMsg = fmt.Sprintf("清理：删除 %d，跳过保护 %d，约释放 %d 字节（候选 %d）",
		report.RemovedFiles, report.SkippedProtected, report.FreedBytes, est.CandidateCount)
}

func (s *Shell) settingsPane(c *ui.Context, t *ui.Theme) {
	prefs := s.services.Prefs()
	ui.Text(c, i18n.T("settings.title")).Bold()
	ui.Text(c, i18n.T("settings.appear")).TextColor(t.TextMuted)
	ui.Text(c, i18n.T("settings.a11y")).TextColor(t.TextMuted)
	ui.Text(c, fmt.Sprintf("%s: %s", i18n.T("settings.library"), s.services.LibraryPath())).TextColor(t.TextMuted)

	box := ui.Checkbox(c, &s.continuousPlay, i18n.T("settings.cont"))
	if box.Changed() {
		_ = s.services.SetContinuousPlay(s.continuousPlay)
	}

	ui.Text(c, i18n.T("settings.rate"))
	ui.Row(c).Gap(6).Children(func() {
		for _, rate := range core.PlaybackRateOptions {
			label := fmt.Sprintf("%gx", rate)
			var clicked bool
			if prefs.PlaybackRate == rate {
				clicked = ui.PrimaryButton(c, label).Clicked()
			} else {
				clicked = ui.Button(c, label).Clicked()
			}
			if clicked {
				_ = s.services.SetPlaybackRate(rate)
			}
		}
	})

	ui.Text(c, i18n.T("settings.skipBack"))
	ui.Row(c).Gap(6).Children(func() {
		for _, sec := range core.SkipSecondOptions {
			label := fmt.Sprintf("%d", sec)
			var clicked bool
			if prefs.SkipBackSec == sec {
				clicked = ui.PrimaryButton(c, label).Clicked()
			} else {
				clicked = ui.Button(c, label).Clicked()
			}
			if clicked {
				_ = s.services.SetSkipSeconds(sec, prefs.SkipForwardSec)
			}
		}
	})

	ui.Text(c, i18n.T("settings.skipFwd"))
	ui.Row(c).Gap(6).Children(func() {
		for _, sec := range core.SkipSecondOptions {
			label := fmt.Sprintf("%d", sec)
			var clicked bool
			if prefs.SkipForwardSec == sec {
				clicked = ui.PrimaryButton(c, label).Clicked()
			} else {
				clicked = ui.Button(c, label).Clicked()
			}
			if clicked {
				_ = s.services.SetSkipSeconds(prefs.SkipBackSec, sec)
			}
		}
	})

	ui.Text(c, i18n.T("settings.refresh"))
	ui.Row(c).Gap(6).Children(func() {
		for _, min := range core.RefreshIntervalOptions {
			label := fmt.Sprintf("%d", min)
			if min == 0 {
				label = "off"
			}
			var clicked bool
			if prefs.RefreshIntervalMin == min {
				clicked = ui.PrimaryButton(c, label).Clicked()
			} else {
				clicked = ui.Button(c, label).Clicked()
			}
			if clicked {
				_ = s.services.SetRefreshIntervalMinutes(min)
			}
		}
	})

	auto := prefs.AutoDownloadDefault
	autoBox := ui.Checkbox(c, &auto, i18n.T("settings.autoDef"))
	if autoBox.Changed() {
		_ = s.services.SetAutoDownloadDefaults(auto, prefs.AutoDownloadLimit)
	}
	ui.Text(c, i18n.T("settings.autoLim"))
	ui.Row(c).Gap(6).Children(func() {
		for _, lim := range []core.AutoDownloadLimit{core.AutoDownloadOne, core.AutoDownloadThree, core.AutoDownloadFive} {
			label := fmt.Sprintf("%d", int(lim))
			var clicked bool
			if prefs.AutoDownloadLimit == lim {
				clicked = ui.PrimaryButton(c, label).Clicked()
			} else {
				clicked = ui.Button(c, label).Clicked()
			}
			if clicked {
				_ = s.services.SetAutoDownloadDefaults(prefs.AutoDownloadDefault, lim)
			}
		}
	})

	if ui.PrimaryButton(c, i18n.T("settings.export")).Clicked() {
		path, err := s.services.ExportDiagnostics()
		if err != nil {
			s.statusMsg = err.Error()
		} else {
			s.statusMsg = path
		}
	}

	ui.Text(c, "Account / 账号").Bold()
	if !s.services.AuthConfigured() {
		ui.Text(c, "Supabase 未配置（设置 SUPABASE_URL / SUPABASE_ANON_KEY）").TextColor(t.TextMuted)
	} else if sess := s.services.AuthSession(); sess != nil {
		ui.Text(c, fmt.Sprintf("已登录：%s", sess.Email))
		if last, err := s.services.LastSyncTime(); err == nil && last != nil {
			ui.Text(c, fmt.Sprintf("上次同步：%s", last.Local().Format("2006-01-02 15:04"))).TextColor(t.TextMuted)
		}
		ui.Row(c).Gap(8).Children(func() {
			if ui.PrimaryButton(c, "立即同步").Disabled(s.accountBusy).Clicked() {
				s.runAccountAction(func() (string, error) {
					res := s.services.SyncNow()
					message := fmt.Sprintf("同步：%s", res.Status)
					if res.Error != "" {
						message += " — " + res.Error
					}
					return message, nil
				})
			}
			if ui.Button(c, "退出登录").Disabled(s.accountBusy).Clicked() {
				s.runAccountAction(func() (string, error) {
					return "已退出", s.services.SignOut(context.Background())
				})
			}
		})
	} else {
		ui.TextInput(c, &s.authEmail).Placeholder("email@example.com").Label("Email").Width(280)
		ui.TextInput(c, &s.authPassword).Placeholder("password").Label("Password").Width(280)
		ui.Row(c).Gap(8).Children(func() {
			if ui.PrimaryButton(c, "登录").Disabled(s.accountBusy || s.authEmail == "" || s.authPassword == "").Clicked() {
				email, pass := s.authEmail, s.authPassword
				s.authPassword = ""
				s.runAccountAction(func() (string, error) {
					return "登录成功", s.services.SignInEmail(context.Background(), email, pass)
				})
			}
			if ui.Button(c, "注册").Disabled(s.accountBusy || s.authEmail == "" || s.authPassword == "").Clicked() {
				email, pass := s.authEmail, s.authPassword
				s.authPassword = ""
				s.runAccountAction(func() (string, error) {
					return "注册成功", s.services.SignUpEmail(context.Background(), email, pass)
				})
			}
		})
	}

	if s.statusMsg != "" {
		ui.Text(c, s.statusMsg).TextColor(t.TextMuted)
	}
}

func (s *Shell) runAccountAction(action func() (string, error)) {
	s.accountBusy = true
	go func() {
		message, err := action()
		s.services.RunOnUI(func() {
			s.accountBusy = false
			if err != nil {
				message = err.Error()
			}
			s.statusMsg = message
		})
	}()
}

func (s *Shell) queuePane(c *ui.Context, t *ui.Theme) {
	ui.Text(c, "播放队列").Bold()
	repo := s.services.Queue()
	if repo == nil {
		ui.Text(c, "库未就绪").TextColor(t.TextMuted)
		return
	}
	items, err := repo.ListQueue()
	if err != nil {
		ui.Text(c, err.Error()).TextColor(t.TextMuted)
		return
	}
	if len(items) == 0 {
		ui.Text(c, "队列为空").TextColor(t.TextMuted)
		return
	}
	for i := range items {
		item := items[i]
		ui.Row(c).Gap(8).AlignItems(ui.Center).Children(func() {
			ui.Text(c, fmt.Sprintf("%d. %s", i+1, item.Title)).Width(360)
			if ui.PrimaryButton(c, "播放").Clicked() {
				if id, ok := item.PlaybackIdentity(); ok {
					s.playIdentity(id)
				}
			}
			if ui.Button(c, "移除").Clicked() {
				_ = s.services.RemoveFromQueue(item.FeedKey, item.EpisodeKey)
			}
		})
	}
}

func (s *Shell) favoritesPane(c *ui.Context, t *ui.Theme) {
	ui.Text(c, "收藏").Bold()
	repo := s.services.Favorites()
	if repo == nil {
		ui.Text(c, "库未就绪").TextColor(t.TextMuted)
		return
	}
	items, err := repo.ListFavorites()
	if err != nil {
		ui.Text(c, err.Error()).TextColor(t.TextMuted)
		return
	}
	if len(items) == 0 {
		ui.Text(c, "暂无收藏").TextColor(t.TextMuted)
		return
	}
	for i := range items {
		item := items[i]
		ui.Row(c).Gap(8).AlignItems(ui.Center).Children(func() {
			ui.Text(c, item.Title).Width(360)
			if ui.PrimaryButton(c, "播放").Disabled(item.EnclosureURL == nil).Clicked() {
				s.playFavorite(item)
			}
			if ui.Button(c, "取消收藏").Clicked() {
				_ = s.services.RemoveFavorite(item.FeedKey, item.EpisodeKey)
			}
		})
	}
}

func (s *Shell) historyPane(c *ui.Context, t *ui.Theme) {
	ui.Row(c).Gap(8).AlignItems(ui.Center).Children(func() {
		ui.Text(c, "收听历史").Bold()
		if ui.Button(c, "清空历史").Clicked() {
			_ = s.services.ClearHistory()
		}
	})
	repo := s.services.History()
	if repo == nil {
		ui.Text(c, "库未就绪").TextColor(t.TextMuted)
		return
	}
	items, err := repo.ListHistory(50)
	if err != nil {
		ui.Text(c, err.Error()).TextColor(t.TextMuted)
		return
	}
	if len(items) == 0 {
		ui.Text(c, "暂无历史").TextColor(t.TextMuted)
		return
	}
	for i := range items {
		item := items[i]
		ui.Row(c).Gap(8).AlignItems(ui.Center).Children(func() {
			ui.Text(c, item.Title).Width(280)
			ui.Text(c, item.LastListenedAt.Local().Format("01-02 15:04")).TextColor(t.TextMuted).Width(100)
			if ui.PrimaryButton(c, "播放").Disabled(item.EnclosureURL == nil).Clicked() {
				s.playHistory(item)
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
		ui.Text(c, i18n.T("player.title")).Bold()
		cur := ctrl.Current()
		if cur == nil {
			ui.Text(c, i18n.T("player.idle")).TextColor(t.TextMuted)
		} else {
			ui.Text(c, cur.Title)
			if cur.PodcastTitle != "" {
				ui.Text(c, cur.PodcastTitle).TextColor(t.TextMuted)
			}
			line := fmt.Sprintf("%s · %s / %s · %gx", ctrl.Status(), formatMs(ctrl.PositionMs()), formatMs(ctrl.DurationMs()), ctrl.Rate())
			if ctrl.Buffering() {
				line += " · " + i18n.T("player.buffering")
			}
			ui.Text(c, line).TextColor(t.TextMuted)
			if err := ctrl.LastError(); err != "" {
				ui.Text(c, err).TextColor(t.TextMuted)
			}
			ui.Row(c).Gap(8).Children(func() {
				if ctrl.Status() == core.PlaybackPlaying {
					if ui.PrimaryButton(c, i18n.T("player.pause")).Clicked() {
						_ = s.services.PausePlayback()
						s.publishNowPlaying()
					}
				} else {
					if ui.PrimaryButton(c, i18n.T("player.resume")).Disabled(s.busy).Clicked() {
						s.playIdentity(*cur)
					}
				}
				if ui.Button(c, fmt.Sprintf("+%ds", ctrl.SkipForwardSec())).Clicked() {
					_ = ctrl.SkipForward()
					s.publishNowPlaying()
				}
				if ui.Button(c, fmt.Sprintf("-%ds", ctrl.SkipBackSec())).Clicked() {
					_ = ctrl.SkipBack()
					s.publishNowPlaying()
				}
			})
		}

		box := ui.Checkbox(c, &s.continuousPlay, i18n.T("settings.cont"))
		if box.Changed() {
			_ = s.services.SetContinuousPlay(s.continuousPlay)
		}
		ui.Row(c).Gap(8).Children(func() {
			ui.Text(c, "睡眠")
			s.sleepButton(c, "关", core.SleepOff)
			s.sleepButton(c, "本集结束", core.SleepEndOfEpisode)
			s.sleepButton(c, "15分", core.SleepMinutes15)
			s.sleepButton(c, "30分", core.SleepMinutes30)
			s.sleepButton(c, "60分", core.SleepMinutes60)
		})
	})
}

func (s *Shell) sleepButton(c *ui.Context, label string, mode core.SleepTimerMode) {
	var btn ui.Element
	if s.sleepMode == mode {
		btn = ui.PrimaryButton(c, label)
	} else {
		btn = ui.Button(c, label)
	}
	if btn.Clicked() {
		s.sleepMode = mode
		if ctrl := s.services.Playback(); ctrl != nil {
			ctrl.SetSleepMode(mode)
		}
	}
}

func (s *Shell) syncPlaybackPrefs() {
	ctrl := s.services.Playback()
	if ctrl == nil {
		return
	}
	s.continuousPlay = ctrl.ContinuousPlay()
	if sleep := ctrl.SleepTimer(); sleep != nil {
		s.sleepMode = sleep.Mode
	}
}

func (s *Shell) bindNowPlayingOnce() {
	if s.nowPlayingBound {
		return
	}
	s.nowPlayingBound = true
	mygo.NowPlaying.OnCommand(func(cmd mygo.MediaCommand, pos time.Duration) {
		ctrl := s.services.Playback()
		if ctrl == nil {
			return
		}
		switch cmd {
		case mygo.MediaPlay:
			if cur := ctrl.Current(); cur != nil {
				s.playIdentity(*cur)
			}
		case mygo.MediaPause, mygo.MediaStop:
			_ = s.services.PausePlayback()
			s.publishNowPlaying()
		case mygo.MediaSeek:
			_ = ctrl.SeekMs(int(pos / time.Millisecond))
			s.publishNowPlaying()
		case mygo.MediaPrevious:
			if ctrl.SeekToStartIfPast() {
				s.publishNowPlaying()
			}
		case mygo.MediaNext:
			if q := s.services.Queue(); q != nil {
				if next, err := q.PeekFront(); err == nil && next != nil {
					if id, ok := next.PlaybackIdentity(); ok {
						if err := s.services.RemoveFromQueue(next.FeedKey, next.EpisodeKey); err == nil {
							s.playIdentity(id)
						}
					}
				}
			}
		}
	})
}

func (s *Shell) publishNowPlaying() {
	ctrl := s.services.Playback()
	if ctrl == nil {
		return
	}
	cur := ctrl.Current()
	if cur == nil {
		mygo.NowPlaying.Clear()
		return
	}
	cmds := mygo.MediaPlay | mygo.MediaPause | mygo.MediaStop | mygo.MediaSeek | mygo.MediaNext | mygo.MediaPrevious
	info := mygo.NowPlayingInfo{
		Title:    cur.Title,
		Artist:   cur.PodcastTitle,
		Album:    cur.PodcastTitle,
		Duration: time.Duration(ctrl.DurationMs()) * time.Millisecond,
		Commands: cmds,
	}
	mygo.NowPlaying.Set(info)
	state := mygo.PlaybackPaused
	if ctrl.Status() == core.PlaybackPlaying {
		state = mygo.PlaybackPlaying
	}
	mygo.NowPlaying.SetPlayback(state, time.Duration(ctrl.PositionMs())*time.Millisecond)
	if cur.ArtworkURL != "" {
		url := cur.ArtworkURL
		title := cur.Title
		go s.fetchArtwork(url, title)
	}
}

func (s *Shell) fetchArtwork(url, title string) {
	if err := netpolicy.Validate(url); err != nil {
		return
	}
	client := &http.Client{
		Timeout: 15 * time.Second,
		CheckRedirect: func(req *http.Request, via []*http.Request) error {
			if len(via) >= 5 {
				return fmt.Errorf("too many redirects")
			}
			return netpolicy.ValidateURL(req.URL)
		},
	}
	resp, err := client.Get(url)
	if err != nil {
		return
	}
	defer resp.Body.Close()
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return
	}
	data, err := io.ReadAll(io.LimitReader(resp.Body, 2<<20))
	if err != nil || len(data) == 0 {
		return
	}
	s.services.RunOnUI(func() {
		ctrl := s.services.Playback()
		if ctrl == nil {
			return
		}
		cur := ctrl.Current()
		if cur == nil || cur.Title != title {
			return
		}
		cmds := mygo.MediaPlay | mygo.MediaPause | mygo.MediaStop | mygo.MediaSeek | mygo.MediaNext | mygo.MediaPrevious
		mygo.NowPlaying.Set(mygo.NowPlayingInfo{
			Title:    cur.Title,
			Artist:   cur.PodcastTitle,
			Album:    cur.PodcastTitle,
			Artwork:  data,
			Duration: time.Duration(ctrl.DurationMs()) * time.Millisecond,
			Commands: cmds,
		})
	})
}

func (s *Shell) togglePlayPause() {
	ctrl := s.services.Playback()
	if ctrl == nil {
		return
	}
	if ctrl.Status() == core.PlaybackPlaying {
		_ = s.services.PausePlayback()
		s.publishNowPlaying()
		return
	}
	if cur := ctrl.Current(); cur != nil {
		s.playIdentity(*cur)
	}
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
	s.fillPodcastMeta(&identity)
	s.playIdentity(identity)
}

func (s *Shell) fillPodcastMeta(id *core.EpisodePlaybackIdentity) {
	subs, err := s.services.ListActiveSubscriptions()
	if err != nil {
		return
	}
	for _, sub := range subs {
		if sub.FeedKey.Raw != id.FeedKey.Raw || sub.Feed == nil {
			continue
		}
		id.PodcastTitle = sub.Feed.Title
		if sub.Feed.ArtworkURL != nil {
			id.ArtworkURL = *sub.Feed.ArtworkURL
		}
		return
	}
}

func (s *Shell) playFavorite(item core.FavoriteSnapshot) {
	if item.EnclosureURL == nil {
		return
	}
	s.playIdentity(core.EpisodePlaybackIdentity{
		FeedKey:      item.FeedKey,
		EpisodeKey:   item.EpisodeKey,
		Title:        item.Title,
		EnclosureURL: *item.EnclosureURL,
		DurationMs:   item.DurationMs,
	})
}

func (s *Shell) playHistory(item core.ListeningHistorySnapshot) {
	if item.EnclosureURL == nil {
		return
	}
	s.playIdentity(core.EpisodePlaybackIdentity{
		FeedKey:      item.FeedKey,
		EpisodeKey:   item.EpisodeKey,
		Title:        item.Title,
		EnclosureURL: *item.EnclosureURL,
		DurationMs:   item.DurationMs,
	})
}

func (s *Shell) playIdentity(ep core.EpisodePlaybackIdentity) {
	s.busy = true
	s.statusMsg = "正在加载音频…"
	_ = s.services.PlayEpisode(ep)
	s.publishNowPlaying()
	// Clear busy once loading finishes (async Play).
	go func() {
		deadline := time.Now().Add(3 * time.Minute)
		for time.Now().Before(deadline) {
			ctrl := s.services.Playback()
			if ctrl == nil {
				return
			}
			st := ctrl.Status()
			if st != core.PlaybackLoading {
				s.services.RunOnUI(func() {
					s.busy = false
					if st == core.PlaybackFailed {
						s.statusMsg = ctrl.LastError()
					} else {
						s.statusMsg = "正在播放"
					}
					s.publishNowPlaying()
				})
				return
			}
			time.Sleep(50 * time.Millisecond)
		}
		s.services.RunOnUI(func() { s.busy = false })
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
