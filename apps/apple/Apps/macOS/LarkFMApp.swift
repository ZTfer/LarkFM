import AppKit
import AuthenticationServices
import LarkFMInfrastructure
import SwiftUI

#if !STORAGE_UI_TEST_HOST
@main
#endif
struct LarkFMApp: App {
    @NSApplicationDelegateAdaptor(LarkFMAppDelegate.self) private var appDelegate
    @State private var services = ApplicationServices(isolatesCloudLibraries: true, cloudAccountsEnabled: false)
    @FocusedValue(\.openLibrarySearch) private var openLibrarySearch
    @State private var googleAuthentication = GoogleAuthenticationSession()

    var body: some Scene {
        let _ = MacRoutePickerInstall.install()
        WindowGroup {
            RootShellView(services: services)
                .id(services.libraryProfileID)
                .frame(minWidth: 600, minHeight: 480)
                .modifier(MacWindowUltraThickBackground())
                .background(MacWindowChrome())
                .onAppear {
                    appDelegate.services = services
                }
        }
        .defaultSize(width: 600, height: 700)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandMenu("LarkFM") {
                Button("Refresh All") {
                    services.refreshAll()
                }
                .keyboardShortcut("r", modifiers: [.command])
                Button("Search") { openLibrarySearch?() }
                    .keyboardShortcut("f", modifiers: .command)
                    .disabled(openLibrarySearch == nil)
                Divider()
                Button("Play/Pause") {
                    services.playback?.togglePlayPause()
                }
                .keyboardShortcut("p", modifiers: [.command, .control])
                Button("Stop Playback") { services.playback?.stopAndClear() }
                    .disabled(services.playback?.current == nil)
                Button("Skip Backward") {
                    services.playback?.skipBackward()
                }
                .keyboardShortcut(.leftArrow, modifiers: [.command, .control])
                Button("Skip Forward") {
                    services.playback?.skipForward()
                }
                .keyboardShortcut(.rightArrow, modifiers: [.command, .control])
                Divider()
                Button("Export Diagnostics") {
                    let text = services.exportDiagnostics()
                    let panel = NSSavePanel()
                    panel.nameFieldStringValue = "larkfm-diagnostics.txt"
                    if panel.runModal() == .OK, let url = panel.url {
                        do {
                            try text.write(to: url, atomically: true, encoding: .utf8)
                        } catch {
                            let alert = NSAlert(error: error)
                            alert.messageText = String(localized: "Could Not Export Diagnostics")
                            alert.runModal()
                        }
                    }
                }
            }
        }

        // DockSpark-style: system Settings scene (⌘, / App menu / SettingsLink).
        Settings {
            SettingsView(services: services) {
                try await services.signInWithGoogle(open: googleAuthentication.open)
            }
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


@MainActor
enum MacClipboard {
    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}


@MainActor
private final class GoogleAuthenticationSession: NSObject, ASWebAuthenticationPresentationContextProviding {
    private var session: ASWebAuthenticationSession?
    private weak var anchor: NSWindow?

    func open(_ url: URL, _ scheme: String) async throws -> URL {
        anchor = NSApp.keyWindow
        guard anchor != nil, session == nil else { throw SyncAuthError.invalidCallback }
        defer {
            session = nil
            anchor = nil
        }
        return try await withCheckedThrowingContinuation { continuation in
            let request = ASWebAuthenticationSession(url: url, callbackURLScheme: scheme) { callback, error in
                if let callback {
                    continuation.resume(returning: callback)
                } else if (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin {
                    continuation.resume(throwing: CancellationError())
                } else {
                    continuation.resume(throwing: error ?? SyncAuthError.invalidCallback)
                }
            }
            request.presentationContextProvider = self
            session = request
            if !request.start() { continuation.resume(throwing: SyncAuthError.invalidCallback) }
        }
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        anchor ?? NSApp.keyWindow ?? ASPresentationAnchor()
    }
}
