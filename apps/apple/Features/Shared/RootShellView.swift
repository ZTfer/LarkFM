import LarkFMInfrastructure
import SwiftUI

/// Shared shell used by macOS and iOS app entries. No AppKit imports.
struct RootShellView: View {
    @Bindable var services: ApplicationServices

    init(services: ApplicationServices) {
        self.services = services
    }

    public var body: some View {
        Group {
            switch services.phase {
            case .idle, .loading:
                ProgressView("Opening library…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .ready:
                NavigationSplitView {
                    List {
                        Section("Library") {
                            Text("Subscriptions")
                            Text("Episodes")
                        }
                    }
                    .navigationTitle("LarkFM")
                } detail: {
                    ContentUnavailableView(
                        "Ready",
                        systemImage: "headphones",
                        description: Text("M1 shell — Feed and playback arrive in M2/E1.")
                    )
                }
            case .unavailable(let message):
                StoreRecoveryView(message: message) {
                    services.retryOpenStore()
                }
            }
        }
        .task {
            if case .idle = services.phase {
                services.bootstrap()
            }
        }
    }
}

struct StoreRecoveryView: View {
    let message: String
    let onRetry: () -> Void

    init(message: String, onRetry: @escaping () -> Void) {
        self.message = message
        self.onRetry = onRetry
    }

    public var body: some View {
        ContentUnavailableView {
            Label("Library Unavailable", systemImage: "externaldrive.badge.exclamationmark")
        } description: {
            Text(message)
            Text("The library was not deleted. You can retry opening it.")
        } actions: {
            Button("Retry", action: onRetry)
                .keyboardShortcut(.defaultAction)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }
}

#Preview("Ready") {
    RootShellView(services: {
        let services = ApplicationServices {
            PersistenceStoreConfiguration(inMemory: true)
        }
        services.bootstrap()
        return services
    }())
}

#Preview("Recovery") {
    StoreRecoveryView(message: "Injected storage failure") {}
}
