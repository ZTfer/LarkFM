import LarkFMCore
import LarkFMInfrastructure
import SwiftUI

/// Shared shell used by macOS and iOS app entries. No AppKit imports.
struct RootShellView: View {
    @Bindable var services: ApplicationServices
    @State private var library: LibraryModel
    @State private var showingAddFeed = false

    init(services: ApplicationServices) {
        self.services = services
        _library = State(initialValue: LibraryModel(services: services))
    }

    var body: some View {
        Group {
            switch services.phase {
            case .idle, .loading:
                ProgressView("Opening library…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .ready:
                librarySplit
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
        .task(id: "\(services.phase)-\(services.libraryRevision)") {
            if case .ready = services.phase {
                await library.reload()
            }
        }
        .sheet(isPresented: $showingAddFeed) {
            AddFeedView(services: services)
        }
    }

    private var librarySplit: some View {
        NavigationSplitView {
            List(selection: Binding(
                get: { library.selectedFeedKey?.rawValue },
                set: { newValue in
                    guard let newValue else { return }
                    let key = FeedKey(rawValue: newValue)
                    Task { await library.select(feedKey: key) }
                }
            )) {
                Section("Subscriptions") {
                    if library.subscriptions.isEmpty {
                        Text("No podcasts yet")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(library.subscriptions) { item in
                            Text(item.feed?.title ?? item.feedKey.rawValue)
                                .tag(item.feedKey.rawValue)
                        }
                    }
                }
            }
            .navigationTitle("LarkFM")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        showingAddFeed = true
                    } label: {
                        Label("Add Podcast", systemImage: "plus")
                    }
                }
            }
        } detail: {
            if library.selectedFeedKey == nil {
                ContentUnavailableView(
                    "Select a Podcast",
                    systemImage: "headphones",
                    description: Text("Add an RSS feed to start building your library.")
                )
            } else {
                List(library.episodes) { episode in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(episode.title.isEmpty ? "Untitled" : episode.title)
                        HStack {
                            if let date = episode.pubDate {
                                Text(date.formatted(date: .abbreviated, time: .omitted))
                            }
                            if let ms = episode.durationMs {
                                Text(durationLabel(ms))
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)
                }
                .navigationTitle(
                    library.subscriptions.first { $0.feedKey == library.selectedFeedKey }?.feed?.title
                        ?? "Episodes"
                )
            }
        }
    }

    private func durationLabel(_ ms: Int) -> String {
        let total = ms / 1000
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%d:%02d", m, s)
    }
}

struct StoreRecoveryView: View {
    let message: String
    let onRetry: () -> Void

    init(message: String, onRetry: @escaping () -> Void) {
        self.message = message
        self.onRetry = onRetry
    }

    var body: some View {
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
