import AppKit
import LarkFMInfrastructure
import SwiftUI

@main
struct LarkFMApp: App {
    @State private var services = ApplicationServices()

    var body: some Scene {
        WindowGroup {
            RootShellView(services: services)
                .frame(minWidth: 720, minHeight: 480)
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                    services.persistPlaybackForTermination()
                }
        }
        .defaultSize(width: 1100, height: 720)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandMenu("LarkFM") {
                Button("Refresh All") {
                    services.refreshAll()
                }
                .keyboardShortcut("r", modifiers: [.command])
                Divider()
                Button("Play/Pause") {
                    services.playback?.togglePlayPause()
                }
                .keyboardShortcut("p", modifiers: [.command])
                Button("Skip Backward") {
                    services.playback?.skipBackward()
                }
                .keyboardShortcut(.leftArrow, modifiers: [.command])
                Button("Skip Forward") {
                    services.playback?.skipForward()
                }
                .keyboardShortcut(.rightArrow, modifiers: [.command])
                Divider()
                Button("Export Diagnostics") {
                    let text = services.exportDiagnostics()
                    let panel = NSSavePanel()
                    panel.nameFieldStringValue = "larkfm-diagnostics.txt"
                    if panel.runModal() == .OK, let url = panel.url {
                        try? text.write(to: url, atomically: true, encoding: .utf8)
                    }
                }
            }
        }

        Settings {
            SettingsView(services: services)
        }
    }
}
