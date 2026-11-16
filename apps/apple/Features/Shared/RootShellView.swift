import LarkFMCore
import LarkFMInfrastructure
import SwiftUI

/// Shared shell used by macOS and iOS app entries. No AppKit imports.
struct RootShellView: View {
    @Bindable var services: ApplicationServices
    @State private var library: LibraryModel
    @State private var showingAddFeed = false
    @Environment(\.scenePhase) private var scenePhase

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
                libraryChrome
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
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                services.persistPlaybackForTermination()
            }
        }
        .sheet(isPresented: $showingAddFeed) {
            AddFeedView(services: services)
        }
    }

    private var libraryChrome: some View {
        VStack(spacing: 0) {
            librarySplit
            if let playback = services.playback {
                Divider()
                PlayerBarView(playback: playback)
            }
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
                    episodeRow(episode)
                }
                .navigationTitle(
                    library.subscriptions.first { $0.feedKey == library.selectedFeedKey }?.feed?.title
                        ?? "Episodes"
                )
            }
        }
    }

    @ViewBuilder
    private func episodeRow(_ episode: EpisodeSnapshot) -> some View {
        HStack(alignment: .center, spacing: 12) {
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
            Spacer(minLength: 8)
            Button {
                play(episode)
            } label: {
                Image(systemName: "play.circle.fill")
                    .font(.title2)
            }
            .buttonStyle(.borderless)
            .disabled(playbackURL(for: episode) == nil)
            .accessibilityLabel("Play \(episode.title.isEmpty ? "episode" : episode.title)")
        }
        .padding(.vertical, 2)
    }

    private func play(_ episode: EpisodeSnapshot) {
        guard let url = playbackURL(for: episode), let playback = services.playback else { return }
        playback.play(
            EpisodePlaybackIdentity(
                feedKey: episode.feedKey,
                episodeKey: episode.episodeKey,
                title: episode.title,
                enclosureURL: url,
                durationMs: episode.durationMs
            )
        )
    }

    private func playbackURL(for episode: EpisodeSnapshot) -> URL? {
        guard let raw = episode.enclosureURL, let url = URL(string: raw),
              url.scheme == "http" || url.scheme == "https" else {
            return nil
        }
        return url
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
