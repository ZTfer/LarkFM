package main

import (
	"log"

	"github.com/egoist/mygo"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/app"
	"github.com/ZTfer/LarkFM/apps/linux-mygo/ui"
)

func main() {
	services := app.NewServices()
	shell := ui.NewShell(services)

	mygo.App.WhenReady(func() {
		win := mygo.NewWindow(mygo.WindowOptions{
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
	})
	if err := mygo.App.Run(); err != nil {
		log.Fatal(err)
	}
}
