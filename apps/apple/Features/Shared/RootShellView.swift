import LarkFMCore
import LarkFMInfrastructure
import SwiftUI

struct RootShellView: View {
    @Bindable var services: ApplicationServices
    @State private var library: LibraryModel
    @State private var showingAddFeed = false
    @State private var clearHistoryConfirm = false
    @State private var episodeDetail: EpisodeSnapshot?
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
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
        ZStack(alignment: .bottom) {
            librarySplit

            if let playback = services.playback, playback.current != nil {
                HStack(spacing: 0) {
                    Spacer(minLength: columnVisibility == .detailOnly ? 16 : 100)
                    PlayerBarView(
                        playback: playback,
                        artworkURL: artworkURL(for: playback.current?.feedKey),
                        publishedAt: nil
                    )
                    Spacer(minLength: 16)
                }
                .padding(.bottom, 16)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: services.playback?.current?.id)
    }

    private var librarySplit: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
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
                Section {
                    sidebarItem("Queue", systemImage: "house", selection: .queue)
                    sidebarItem("Search", systemImage: "square.grid.2x2", selection: .search)
                    sidebarItem("Favorites", systemImage: "star", selection: .favorites)
                    sidebarItem("Downloads", systemImage: "externaldrive", selection: .downloads)
                    sidebarItem("History", systemImage: "clock", selection: .history)
                    #if os(iOS)
                    sidebarItem("Settings", systemImage: "gearshape", selection: .settings)
                    #endif
                }

                Section("Subscriptions") {
                    if library.activeSubscriptions.isEmpty {
                        Text("No podcasts yet")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(library.activeSubscriptions) { item in
                            HStack(spacing: 8) {
                                PodcastArtworkView(
                                    urlString: item.feed?.artworkURL,
                                    size: 22,
                                    cornerRadius: 4
                                )
                                Text(item.feed?.title ?? item.feedKey.rawValue)
                                    .lineLimit(1)
                            }
                            .tag(LibrarySidebarSelection.subscription(item.feedKey.rawValue))
                            .listRowBackground(sidebarRowBackground(isSelected: library.selection == .subscription(item.feedKey.rawValue)))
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
                                .listRowBackground(sidebarRowBackground(isSelected: library.selection == .subscription(item.feedKey.rawValue)))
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
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 168, ideal: 196, max: 280)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                #if os(macOS)
                HStack {
                    SettingsLink {
                        Label("Settings", systemImage: "gearshape")
                            .labelStyle(.iconOnly)
                            .font(.system(size: 13))
                            .frame(width: 28, height: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .help("Settings")
                    .accessibilityLabel("Settings")
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 10)
                #endif
            }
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
                .toolbar {
                    if let playback = services.playback {
                        ToolbarItemGroup(placement: .primaryAction) {
                            PlaybackTopActions(playback: playback)
                            Button {
                                withAnimation {
                                    columnVisibility = columnVisibility == .detailOnly ? .all : .detailOnly
                                }
                            } label: {
                                Image(systemName: "sidebar.trailing")
                            }
                            .help("Toggle Sidebar")
                        }
                    }
                }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    // Reserve space so list content clears the floating player.
                    Color.clear.frame(height: services.playback?.current == nil ? 0 : 84)
                }
        }
    }

    @ViewBuilder
    private func sidebarItem(
        _ title: String,
        systemImage: String,
        selection: LibrarySidebarSelection
    ) -> some View {
        Label(title, systemImage: systemImage)
            .tag(selection)
            .listRowBackground(sidebarRowBackground(isSelected: library.selection == selection))
    }

    private func sidebarRowBackground(isSelected: Bool) -> some View {
        RoundedRectangle(cornerRadius: 20, style: .continuous)
            .fill(isSelected ? Color.primary.opacity(0.06) : Color.clear)
            .padding(.vertical, 1)
    }

    private func artworkURL(for feedKey: FeedKey?) -> String? {
        guard let feedKey else { return nil }
        return (library.activeSubscriptions + library.cancelledSubscriptions)
            .first { $0.feedKey == feedKey }?
            .feed?
            .artworkURL
    }

    private func isPlaying(_ feedKey: FeedKey, episodeKey: EpisodeKey) -> Bool {
        guard let current = services.playback?.current,
              case .playing = services.playback?.status else { return false }
        return current.feedKey == feedKey && current.episodeKey == episodeKey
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
                description: Text("Open Settings from the app menu, or press ⌘,")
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
                    EpisodeFeedRow(
                        title: item.title,
                        durationMs: item.durationMs,
                        artworkURL: artworkURL(for: item.feedKey),
                        isPlaying: isPlaying(item.feedKey, episodeKey: item.episodeKey),
                        playEnabled: item.playbackIdentity != nil,
                        onPlay: {
                            if let identity = item.playbackIdentity {
                                if isPlaying(item.feedKey, episodeKey: item.episodeKey) {
                                    services.playback?.togglePlayPause()
                                } else {
                                    services.playback?.play(identity)
                                }
                            }
                        }
                    ) {
                        Button("Play Next") {
                            if let identity = item.playbackIdentity {
                                services.playback?.play(identity)
                            }
                        }
                        Button("Remove from Queue", role: .destructive) {
                            Task {
                                await services.removeFromQueue(
                                    feedKey: item.feedKey,
                                    episodeKey: item.episodeKey
                                )
                            }
                        }
                    }
                    .listRowSeparator(.hidden)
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
        .listStyle(.plain)
        .navigationTitle("Queue")
    }

    private var favoritesDetail: some View {
        List {
            if library.favorites.isEmpty {
                Text("No favorites")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(library.favorites) { item in
                    EpisodeFeedRow(
                        title: item.title,
                        durationMs: item.durationMs,
                        artworkURL: artworkURL(for: item.feedKey),
                        isPlaying: isPlaying(item.feedKey, episodeKey: item.episodeKey),
                        playEnabled: item.enclosureURL != nil,
                        onPlay: {
                            if isPlaying(item.feedKey, episodeKey: item.episodeKey) {
                                services.playback?.togglePlayPause()
                            } else {
                                playFavorite(item)
                            }
                        }
                    ) {
                        Button("Play") { playFavorite(item) }
                    }
                    .listRowSeparator(.hidden)
                }
            }
        }
        .listStyle(.plain)
        .navigationTitle("Favorites")
    }

    private var historyDetail: some View {
        List {
            if library.history.isEmpty {
                Text("No listening history")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(library.history) { item in
                    EpisodeFeedRow(
                        title: item.title,
                        pubDate: item.lastListenedAt,
                        durationMs: item.durationMs,
                        artworkURL: artworkURL(for: item.feedKey),
                        isPlaying: isPlaying(item.feedKey, episodeKey: item.episodeKey),
                        playEnabled: item.enclosureURL != nil,
                        onPlay: {
                            if isPlaying(item.feedKey, episodeKey: item.episodeKey) {
                                services.playback?.togglePlayPause()
                            } else {
                                playHistory(item)
                            }
                        }
                    ) {
                        Button("Play") { playHistory(item) }
                    }
                    .listRowSeparator(.hidden)
                }
            }
        }
        .listStyle(.plain)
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
                        .listRowSeparator(.hidden)
                        .onAppear {
                            Task { await library.loadMoreEpisodes() }
                        }
                    }
                }
                .listStyle(.plain)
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
        EpisodeFeedRow(
            title: episode.title,
            summary: episode.summary,
            pubDate: episode.pubDate,
            durationMs: episode.durationMs,
            artworkURL: artworkURL(for: episode.feedKey),
            isPlaying: isPlaying(episode.feedKey, episodeKey: episode.episodeKey),
            playEnabled: episode.enclosureURL != nil,
            onPlay: {
                if isPlaying(episode.feedKey, episodeKey: episode.episodeKey) {
                    services.playback?.togglePlayPause()
                } else {
                    Task { await services.playEpisode(episode) }
                }
            },
            onOpen: { episodeDetail = episode }
        ) {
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
        .listRowSeparator(.hidden)
        .accessibilityHint("Double tap to open episode details")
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
