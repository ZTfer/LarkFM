import AppKit
import LarkFMInfrastructure
import SwiftUI

@main
struct LarkFMApp: App {
    @NSApplicationDelegateAdaptor(LarkFMAppDelegate.self) private var appDelegate
    @State private var services = ApplicationServices()

    var body: some Scene {
        WindowGroup {
            RootShellView(services: services)
                .frame(minWidth: 720, minHeight: 480)
                .modifier(MacWindowUltraThickBackground())
                .background(MacWindowChrome())
                .onAppear {
                    appDelegate.services = services
                }
        }
        .defaultSize(width: 1100, height: 720)
        .windowStyle(.hiddenTitleBar)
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

        // DockSpark-style: system Settings scene (⌘, / App menu / SettingsLink).
        Settings {
            SettingsView(services: services)
        }
        .windowResizability(.contentSize)
    }
}

/// Full-window UltraThick material. `.window` placement needs macOS 15+.
private struct MacWindowUltraThickBackground: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content.containerBackground(.ultraThickMaterial, for: .window)
        } else {
            content.background(.ultraThickMaterial)
        }
    }
}

@MainActor
final class LarkFMAppDelegate: NSObject, NSApplicationDelegate {
    var services: ApplicationServices?

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let services else { return .terminateNow }
        Task { @MainActor in
            await services.persistPlaybackForTermination()
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
