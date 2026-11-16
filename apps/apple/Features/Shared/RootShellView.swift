import LarkFMCore
import LarkFMInfrastructure
import SwiftUI

struct RootShellView: View {
    @Bindable var services: ApplicationServices
    @State private var library: LibraryModel
    @State private var showingAddFeed = false
    @State private var clearHistoryConfirm = false
    @State private var episodeDetail: EpisodeSnapshot?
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
        .task(id: "\(services.phase)-\(services.libraryRevision)-\(services.queueRevision)") {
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
        .sheet(item: $episodeDetail) { episode in
            EpisodeDetailView(episode: episode, services: services)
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
        .confirmationDialog(
            "Clear listening history? Progress and favorites are kept.",
            isPresented: $clearHistoryConfirm,
            titleVisibility: .visible
        ) {
            Button("Clear History", role: .destructive) {
                Task {
                    await services.clearListeningHistory()
                    await library.reload()
                }
            }
            Button("Cancel", role: .cancel) {}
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
                get: { library.selection },
                set: { newValue in
                    guard let newValue else { return }
                    library.selection = newValue
                    if case .subscription(let raw) = newValue {
                        Task { await library.selectSubscription(feedKey: FeedKey(rawValue: raw)) }
                    }
                }
            )) {
                Section("Library") {
                    Label("Search", systemImage: "magnifyingglass")
                        .tag(LibrarySidebarSelection.search)
                    Label("Queue", systemImage: "list.bullet")
                        .tag(LibrarySidebarSelection.queue)
                    Label("Favorites", systemImage: "star")
                        .tag(LibrarySidebarSelection.favorites)
                    Label("History", systemImage: "clock")
                        .tag(LibrarySidebarSelection.history)
                    Label("Downloads", systemImage: "arrow.down.circle")
                        .tag(LibrarySidebarSelection.downloads)
                    #if os(iOS)
                    Label("Settings", systemImage: "gearshape")
                        .tag(LibrarySidebarSelection.settings)
                    #endif
                }
                Section("Subscriptions") {
                    if library.activeSubscriptions.isEmpty {
                        Text("No podcasts yet")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(library.activeSubscriptions) { item in
                            Text(item.feed?.title ?? item.feedKey.rawValue)
                                .tag(LibrarySidebarSelection.subscription(item.feedKey.rawValue))
                                .contextMenu {
                                    Button("Refresh") { services.refresh(feedKey: item.feedKey) }
                                    Button("Cancel Subscription") {
                                        Task {
                                            await library.selectSubscription(feedKey: item.feedKey)
                                            await library.cancelSelected()
                                        }
                                    }
                                    Button("Delete…", role: .destructive) {
                                        library.selection = .subscription(item.feedKey.rawValue)
                                        library.confirmDeleteSelected()
                                    }
                                }
                        }
                    }
                }
                if !library.cancelledSubscriptions.isEmpty {
                    Section("Cancelled") {
                        ForEach(library.cancelledSubscriptions) { item in
                            Text(item.feed?.title ?? item.feedKey.rawValue)
                                .tag(LibrarySidebarSelection.subscription(item.feedKey.rawValue))
                                .contextMenu {
                                    Button("Resubscribe") {
                                        Task {
                                            await library.selectSubscription(feedKey: item.feedKey)
                                            await library.resubscribeSelected()
                                        }
                                    }
                                    Button("Delete…", role: .destructive) {
                                        library.selection = .subscription(item.feedKey.rawValue)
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
                    Button { showingAddFeed = true } label: {
                        Label("Add Podcast", systemImage: "plus")
                    }
                    .help("Add Podcast")
                }
                ToolbarItem(placement: .automatic) {
                    Button { services.refreshAll() } label: {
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
            detailContent
        }
    }

    @ViewBuilder
    private var detailContent: some View {
        switch library.selection {
        case .search:
            SearchView(services: services)
        case .queue:
            queueDetail
        case .favorites:
            favoritesDetail
        case .history:
            historyDetail
        case .downloads:
            DownloadsView(services: services)
        case .settings:
            #if os(iOS)
            SettingsView(services: services)
            #else
            ContentUnavailableView(
                "Settings",
                systemImage: "gearshape",
                description: Text("Open Settings from the LarkFM menu, or press ⌘,")
            )
            #endif
        case .subscription:
            subscriptionDetail
        case nil:
            ContentUnavailableView(
                "Select a Podcast",
                systemImage: "headphones",
                description: Text("Add an RSS feed to start building your library.")
            )
        }
    }

    private var queueDetail: some View {
        List {
            if library.queue.isEmpty {
                Text("Queue is empty")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(library.queue) { item in
                    HStack {
                        Text(item.title.isEmpty ? "Untitled" : item.title)
                        Spacer()
                        Button("Play") {
                            if let identity = item.playbackIdentity {
                                services.playback?.play(identity)
                            }
                        }
                        .buttonStyle(.borderless)
                    }
                }
                .onMove { indices, offset in
                    Task {
                        try? await services.queueRepository?.move(fromOffsets: indices, toOffset: offset)
                        services.queueRevision &+= 1
                    }
                }
                .onDelete { indexSet in
                    Task {
                        for index in indexSet {
                            let item = library.queue[index]
                            await services.removeFromQueue(
                                feedKey: item.feedKey,
                                episodeKey: item.episodeKey
                            )
                        }
                    }
                }
            }
        }
        .navigationTitle("Queue")
    }

    private var favoritesDetail: some View {
        List {
            if library.favorites.isEmpty {
                Text("No favorites")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(library.favorites) { item in
                    HStack {
                        Text(item.title.isEmpty ? "Untitled" : item.title)
                        Spacer()
                        Button("Play") { playFavorite(item) }
                            .buttonStyle(.borderless)
                    }
                }
            }
        }
        .navigationTitle("Favorites")
    }

    private var historyDetail: some View {
        List {
            if library.history.isEmpty {
                Text("No listening history")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(library.history) { item in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(item.title.isEmpty ? "Untitled" : item.title)
                            Text(item.lastListenedAt.formatted())
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Play") { playHistory(item) }
                            .buttonStyle(.borderless)
                    }
                }
            }
        }
        .navigationTitle("History")
        .toolbar {
            ToolbarItem(placement: .destructiveAction) {
                Button("Clear") { clearHistoryConfirm = true }
                    .disabled(library.history.isEmpty)
            }
        }
    }

    @ViewBuilder
    private var subscriptionDetail: some View {
        if library.selectedFeedKey == nil {
            ContentUnavailableView("Select a Podcast", systemImage: "headphones")
        } else {
            VStack(spacing: 0) {
                if let sub = library.selectedSubscription {
                    detailHeader(sub)
                    Divider()
                }
                List {
                    ForEach(library.episodes) { episode in
                        episodeRow(episode)
                            .contentShape(Rectangle())
                            .onTapGesture { episodeDetail = episode }
                    }
                    if library.hasMoreEpisodes {
                        HStack {
                            Spacer()
                            if library.isLoadingMoreEpisodes {
                                ProgressView()
                            } else {
                                Button("Load More") {
                                    Task { await library.loadMoreEpisodes() }
                                }
                                .accessibilityLabel(Text("Load More"))
                            }
                            Spacer()
                        }
                        .onAppear {
                            Task { await library.loadMoreEpisodes() }
                        }
                    }
                }
            }
            .navigationTitle(library.selectedSubscription?.feed?.title ?? "Episodes")
        }
    }

    @ViewBuilder
    private func detailHeader(_ sub: SubscriptionSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                PodcastArtworkView(urlString: sub.feed?.artworkURL, size: 80)
                VStack(alignment: .leading, spacing: 4) {
                    if let author = sub.feed?.author, !author.isEmpty {
                        Text(author).font(.subheadline).foregroundStyle(.secondary)
                    }
                    let summary = PlainTextHTML.strip(sub.feed?.summary)
                    if !summary.isEmpty {
                        Text(summary)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(4)
                    }
                    if let refreshed = sub.lastRefreshedAt {
                        Text("Last refresh \(refreshed.formatted())")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 8)
                if sub.status == .active {
                    Button("Refresh") { services.refresh(feedKey: sub.feedKey) }
                        .accessibilityLabel(Text("Refresh"))
                    Button("Download Visible") {
                        Task { _ = await services.downloadAllVisible(library.episodes) }
                    }
                    Button("Cancel Subscription") { Task { await library.cancelSelected() } }
                } else {
                    Button("Resubscribe") { Task { await library.resubscribeSelected() } }
                }
                Button("Delete…", role: .destructive) { library.confirmDeleteSelected() }
            }
            Toggle(
                "Auto-download new episodes",
                isOn: Binding(
                    get: { sub.autoDownloadEnabled },
                    set: { enabled in
                        Task {
                            _ = try? await services.subscriptionRepository?.updateAutoDownload(
                                feedKey: sub.feedKey,
                                enabled: enabled,
                                limit: sub.autoDownloadLimit
                            )
                            services.libraryRevision &+= 1
                        }
                    }
                )
            )
            .toggleStyle(.switch)
            if sub.autoDownloadEnabled {
                Picker(
                    "Limit",
                    selection: Binding(
                        get: { sub.autoDownloadLimit },
                        set: { limit in
                            Task {
                                _ = try? await services.subscriptionRepository?.updateAutoDownload(
                                    feedKey: sub.feedKey,
                                    enabled: true,
                                    limit: limit
                                )
                                services.libraryRevision &+= 1
                            }
                        }
                    )
                ) {
                    ForEach(AutoDownloadLimit.allCases, id: \.rawValue) { limit in
                        Text("Latest \(limit.rawValue)").tag(limit)
                    }
                }
                .pickerStyle(.segmented)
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
                Task { await services.playEpisode(episode) }
            } label: {
                Image(systemName: "play.circle.fill").font(.title2)
            }
            .buttonStyle(.borderless)
            .disabled(episode.enclosureURL == nil)
            .accessibilityLabel("Play")
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(episode.title.isEmpty ? "Untitled" : episode.title)
        .accessibilityHint("Double tap to open episode details")
        .contextMenu {
            Button("Details") { episodeDetail = episode }
            Button("Play Next") { Task { await services.playNext(episode) } }
            Button("Add to End") { Task { await services.addToEnd(episode) } }
            Button("Download") { Task { await services.download(episode) } }
            Button("Favorite") { Task { await services.toggleFavorite(episode) } }
            Button("Mark Played") {
                Task { await services.markEpisode(episode, completed: true) }
            }
            Button("Mark Unplayed") {
                Task { await services.markEpisode(episode, completed: false) }
            }
        }
    }

    private func playFavorite(_ item: FavoriteSnapshot) {
        guard let raw = item.enclosureURL, let url = URL(string: raw) else { return }
        services.playback?.play(
            EpisodePlaybackIdentity(
                feedKey: item.feedKey,
                episodeKey: item.episodeKey,
                title: item.title,
                enclosureURL: url,
                durationMs: item.durationMs
            )
        )
    }

    private func playHistory(_ item: ListeningHistorySnapshot) {
        guard let raw = item.enclosureURL, let url = URL(string: raw) else { return }
        services.playback?.play(
            EpisodePlaybackIdentity(
                feedKey: item.feedKey,
                episodeKey: item.episodeKey,
                title: item.title,
                enclosureURL: url,
                durationMs: item.durationMs
            )
        )
    }

    private func durationLabel(_ ms: Int) -> String {
        let total = ms / 1000
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
        return String(format: "%d:%02d", m, s)
    }
}

struct StoreRecoveryView: View {
    let message: String
    let onRetry: () -> Void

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
