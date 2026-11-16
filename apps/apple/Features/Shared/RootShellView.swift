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
            } else if phase == .active {
                Task { await services.refreshCoordinator?.refreshDueSubscriptions() }
            }
        }
        .sheet(isPresented: $showingAddFeed) {
            AddFeedView(services: services)
        }
        .confirmationDialog(
            "Delete this podcast and all related data?",
            isPresented: Binding(
                get: { library.deleteConfirmFeedKey != nil },
                set: { if !$0 { library.deleteConfirmFeedKey = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                Task { await library.performDelete() }
            }
            Button("Cancel", role: .cancel) {
                library.deleteConfirmFeedKey = nil
            }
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
                    if library.activeSubscriptions.isEmpty {
                        Text("No podcasts yet")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(library.activeSubscriptions) { item in
                            subscriptionLabel(item)
                                .tag(item.feedKey.rawValue)
                                .contextMenu {
                                    Button("Refresh") {
                                        services.refresh(feedKey: item.feedKey)
                                    }
                                    Button("Cancel Subscription") {
                                        Task {
                                            await library.select(feedKey: item.feedKey)
                                            await library.cancelSelected()
                                        }
                                    }
                                    Button("Delete…", role: .destructive) {
                                        library.selectedFeedKey = item.feedKey
                                        library.confirmDeleteSelected()
                                    }
                                }
                        }
                    }
                }
                if !library.cancelledSubscriptions.isEmpty {
                    Section("Cancelled") {
                        ForEach(library.cancelledSubscriptions) { item in
                            subscriptionLabel(item)
                                .tag(item.feedKey.rawValue)
                                .contextMenu {
                                    Button("Resubscribe") {
                                        Task {
                                            await library.select(feedKey: item.feedKey)
                                            await library.resubscribeSelected()
                                        }
                                    }
                                    Button("Delete…", role: .destructive) {
                                        library.selectedFeedKey = item.feedKey
                                        library.confirmDeleteSelected()
                                    }
                                }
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
                ToolbarItem(placement: .automatic) {
                    Button {
                        services.refreshAll()
                    } label: {
                        if services.refreshCoordinator?.isRefreshingAll == true {
                            ProgressView()
                        } else {
                            Label("Refresh", systemImage: "arrow.clockwise")
                        }
                    }
                    .disabled(library.activeSubscriptions.isEmpty)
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
                VStack(spacing: 0) {
                    if let sub = library.selectedSubscription {
                        detailHeader(sub)
                        Divider()
                    }
                    List(library.episodes) { episode in
                        episodeRow(episode)
                    }
                }
                .navigationTitle(
                    library.selectedSubscription?.feed?.title ?? "Episodes"
                )
            }
        }
    }

    @ViewBuilder
    private func subscriptionLabel(_ item: SubscriptionSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(item.feed?.title ?? item.feedKey.rawValue)
            if let error = item.lastRefreshError, !error.isEmpty {
                Text("Refresh failed")
                    .font(.caption2)
                    .foregroundStyle(.red)
            }
        }
    }

    @ViewBuilder
    private func detailHeader(_ sub: SubscriptionSnapshot) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                if let author = sub.feed?.author, !author.isEmpty {
                    Text(author)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                if let refreshed = sub.lastRefreshedAt {
                    Text("Last refresh \(refreshed.formatted())")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let error = sub.lastRefreshError {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .lineLimit(2)
                }
            }
            Spacer()
            if sub.status == .active {
                Button("Refresh") { services.refresh(feedKey: sub.feedKey) }
                Button("Cancel Subscription") {
                    Task { await library.cancelSelected() }
                }
            } else {
                Button("Resubscribe") {
                    Task { await library.resubscribeSelected() }
                }
            }
            Button("Delete…", role: .destructive) {
                library.confirmDeleteSelected()
            }
        }
        .padding(12)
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
