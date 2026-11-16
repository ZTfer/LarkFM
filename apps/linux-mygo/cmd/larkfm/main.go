package main

import (
	"log"
	"os"
	"path/filepath"
	"runtime"

	"github.com/egoist/mygo"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/app"
	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/core"
	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/i18n"
	"github.com/ZTfer/LarkFM/apps/linux-mygo/ui"
)

func main() {
	if !mygo.App.RequestSingleInstanceLock() {
		return
	}

	services := app.NewServices()
	shell := ui.NewShell(services)

	var (
		win  *mygo.Window
		tray *mygo.Tray
	)

	showMain := func() {
		if win == nil {
			return
		}
		if win.IsMinimized() {
			win.Restore()
		}
		win.Show()
		win.Focus()
		mygo.App.Focus()
	}

	mygo.App.WhenReady(func() {
		win = mygo.NewWindow(mygo.WindowOptions{
			Title:     "LarkFM",
			Width:     960,
			Height:    720,
			MinWidth:  640,
			MinHeight: 480,
			StateKey:  "main",
			Content:   shell.Content(),
		})
		services.SetRedraw(func() {
			win.Invalidate()
		})
		services.SetUpdate(func(fn func()) {
			win.Update(fn)
		})
		services.Bootstrap()

		menu := mygo.NewMenu([]*mygo.MenuItem{
			{Label: i18n.T("tray.show"), Click: func(*mygo.MenuItem, *mygo.Window) { showMain() }},
			{Label: i18n.T("tray.playPause"), Click: func(*mygo.MenuItem, *mygo.Window) {
				ctrl := services.Playback()
				if ctrl == nil {
					return
				}
				if ctrl.Status() == core.PlaybackPlaying {
					_ = services.PausePlayback()
					return
				}
				if cur := ctrl.Current(); cur != nil {
					_ = services.PlayEpisode(*cur)
				}
			}},
			mygo.Separator(),
			{Label: i18n.T("tray.quit"), Click: func(*mygo.MenuItem, *mygo.Window) { mygo.App.Quit() }},
		})

		var err error
		tray, err = mygo.NewTray(mygo.TrayOptions{
			ID:      "larkfm",
			Icon:    loadTrayIcon(),
			ToolTip: "LarkFM",
			Menu:    menu,
		})
		if err != nil {
			log.Printf("tray unavailable: %v", err)
			tray = nil
		}

		win.OnClose(func(e *mygo.CloseEvent) {
			if tray != nil || runtime.GOOS == "darwin" {
				e.PreventDefault()
				win.Hide()
				return
			}
			mygo.App.Quit()
		})
	})

	mygo.App.OnActivate(func(bool) { showMain() })
	mygo.App.OnSecondInstance(func([]string, string) { showMain() })
	mygo.App.OnBeforeQuit(func(*mygo.QuitEvent) {
		if ctrl := services.Playback(); ctrl != nil {
			_ = ctrl.Pause()
		}
		_ = services.Close()
	})
	mygo.App.OnWillQuit(func(*mygo.QuitEvent) {
		if tray != nil {
			tray.Destroy()
			tray = nil
		}
	})
	mygo.App.OnWindowAllClosed(func() {})

	if err := mygo.App.Run(); err != nil {
		log.Fatal(err)
	}
}

func loadTrayIcon() []byte {
	candidates := []string{"resources/icon.png"}
	if ex, err := os.Executable(); err == nil {
		dir := filepath.Dir(ex)
		candidates = append(candidates,
			filepath.Join(dir, "resources", "icon.png"),
			filepath.Join(dir, "..", "Resources", "icon.png"),
		)
	}
	for _, p := range candidates {
		if b, err := os.ReadFile(p); err == nil && len(b) > 0 {
			return b
		}
	}
	return nil
}
