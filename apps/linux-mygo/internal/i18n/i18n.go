// Package i18n provides a tiny shell catalog that follows the process locale.
// There is no in-app language switch (MVP).
package i18n

import (
	"os"
	"strings"
	"sync"
)

// Lang is a supported UI language.
type Lang string

const (
	LangEN Lang = "en"
	LangZH Lang = "zh"
)

var (
	mu       sync.RWMutex
	current  = detect()
	catalogs = map[Lang]map[string]string{
		LangEN: en,
		LangZH: zh,
	}
)

// T returns the localized string for key.
func T(key string) string {
	mu.RLock()
	lang := current
	mu.RUnlock()
	if m := catalogs[lang]; m != nil {
		if v, ok := m[key]; ok {
			return v
		}
	}
	if m := catalogs[LangEN]; m != nil {
		if v, ok := m[key]; ok {
			return v
		}
	}
	return key
}

// Current returns the active language.
func Current() Lang {
	mu.RLock()
	defer mu.RUnlock()
	return current
}

// SetForTests overrides the language (tests only).
func SetForTests(lang Lang) {
	mu.Lock()
	current = lang
	mu.Unlock()
}

func detect() Lang {
	for _, key := range []string{"LC_ALL", "LC_MESSAGES", "LANG"} {
		v := os.Getenv(key)
		if v == "" || v == "C" || v == "POSIX" {
			continue
		}
		lower := strings.ToLower(v)
		if strings.HasPrefix(lower, "zh") {
			return LangZH
		}
		return LangEN
	}
	return LangEN
}

var en = map[string]string{
	"nav.library":       "Library",
	"nav.search":        "Search",
	"nav.downloads":     "Downloads",
	"nav.queue":         "Queue",
	"nav.favorites":     "Favorites",
	"nav.history":       "History",
	"nav.settings":      "Settings",
	"phase.opening":     "Opening local library…",
	"phase.unavailable": "Cannot open local library",
	"phase.retry":       "Retry",
	"player.title":      "Player",
	"player.idle":       "Nothing playing",
	"player.pause":      "Pause",
	"player.resume":     "Resume",
	"player.buffering":  "Buffering…",
	"settings.title":    "Settings",
	"settings.library":  "Library path",
	"settings.export":   "Export diagnostics",
	"settings.a11y":     "Keyboard: Space play/pause. Status is shown as text, not color alone.",
	"settings.refresh":  "Auto-refresh (minutes)",
	"settings.rate":     "Playback speed",
	"settings.skipBack": "Skip back (sec)",
	"settings.skipFwd":  "Skip forward (sec)",
	"settings.cont":     "Continuous play",
	"settings.autoDef":  "Default auto-download for new subscriptions",
	"settings.autoLim":  "Default auto-download limit",
	"settings.appear":   "Appearance follows the system. No in-app theme.",
	"tray.show":         "Show LarkFM",
	"tray.playPause":    "Play/Pause",
	"tray.quit":         "Quit",
	"account.title":     "Account",
}

var zh = map[string]string{
	"nav.library":       "资料库",
	"nav.search":        "搜索",
	"nav.downloads":     "下载",
	"nav.queue":         "队列",
	"nav.favorites":     "收藏",
	"nav.history":       "历史",
	"nav.settings":      "设置",
	"phase.opening":     "正在打开本地资料库…",
	"phase.unavailable": "无法打开本地资料库",
	"phase.retry":       "重试",
	"player.title":      "播放器",
	"player.idle":       "未在播放",
	"player.pause":      "暂停",
	"player.resume":     "继续",
	"player.buffering":  "缓冲中…",
	"settings.title":    "设置",
	"settings.library":  "资料库路径",
	"settings.export":   "导出诊断",
	"settings.a11y":     "快捷键：空格播放/暂停。状态用文字表示，不单靠颜色。",
	"settings.refresh":  "自动刷新（分钟）",
	"settings.rate":     "播放倍速",
	"settings.skipBack": "后退秒数",
	"settings.skipFwd":  "前进秒数",
	"settings.cont":     "连续播放",
	"settings.autoDef":  "新订阅默认自动下载",
	"settings.autoLim":  "默认自动下载上限",
	"settings.appear":   "外观跟随系统，无应用内主题。",
	"tray.show":         "显示 LarkFM",
	"tray.playPause":    "播放/暂停",
	"tray.quit":         "退出",
	"account.title":     "账号",
}
