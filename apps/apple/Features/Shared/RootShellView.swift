import LarkFMCore
import LarkFMInfrastructure
import SwiftUI

struct RootShellView: View {
    @Bindable var services: ApplicationServices
    @State private var model: RootShellViewModel
    @State private var downloadPodcast: SubscriptionSnapshot?
    @Environment(\.scenePhase) private var scenePhase

    private var library: LibraryModel { model.library }

    init(services: ApplicationServices) {
        self.services = services
        _model = State(initialValue: RootShellViewModel(services: services))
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
                StoreRecoveryView(
                    message: UserFacingText.message(message),
                    onRetry: { services.retryOpenStore() },
                    onResetLibrary: { services.resetLibraryAndReopen() }
                )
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
                Task { await services.persistPlaybackForTermination() }
            } else if phase == .active {
                Task { await services.refreshCoordinator?.refreshDueSubscriptions() }
            }
        }
        .sheet(isPresented: $model.showingAddFeed) {
            AddFeedView(services: services)
        }
        .sheet(item: $downloadPodcast) { podcast in
            EpisodeBatchDownloadView(services: services, podcast: podcast)
        }
        .confirmationDialog(
            podcastConfirmationTitle,
            isPresented: Binding(
                get: { library.podcastConfirmation != nil },
                set: { if !$0 { library.podcastConfirmation = nil } }
            ),
            titleVisibility: .visible,
            presenting: library.podcastConfirmation
        ) { action in
            switch action {
            case .unsubscribe:
                Button("Unsubscribe") { Task { await library.performPodcastAction(action) } }
            case .delete:
                Button("Delete Podcast and Data", role: .destructive) {
                    Task { await library.performPodcastAction(action) }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { action in
            switch action {
            case .unsubscribe:
                Text("New episodes will no longer refresh or download automatically. Your downloads, queue, favorites and listening progress are kept.")
            case .delete:
                Text("This removes the podcast’s downloads, queue entries, favorites, listening history and progress from this Mac.")
            }
        }
        .alert("Could Not Update Podcast", isPresented: Binding(
            get: { library.podcastActionError != nil },
            set: { if !$0 { library.podcastActionError = nil } }
        )) {
            Button("OK") { library.podcastActionError = nil }
        } message: {
            Text(library.podcastActionError ?? "")
        }
        .confirmationDialog(
            "Clear listening history? Progress and favorites are kept.",
            isPresented: $model.clearHistoryConfirm,
            titleVisibility: .visible
        ) {
            Button("Clear History", role: .destructive) {
                Task {
                    await services.clearListeningHistory()
                    await library.loadHistory(reset: true)
                }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private var podcastConfirmationTitle: String {
        if case .delete = library.podcastConfirmation {
            return String(localized: "Delete this podcast and its data?")
        }
        return String(localized: "Unsubscribe from this podcast?")
    }

    private var libraryChrome: some View {
        #if os(macOS)
        macDesktop
        #else
        librarySplit
            .overlay(alignment: .bottom) { playerBar }
        #endif
    }

    #if os(macOS)
    private var macDesktop: some View {
        HStack(spacing: 0) {
            SidebarView(
                selection: model.sidebarSelection,
                onSelect: model.select,
                onAddPodcast: model.showAddPodcast
            )
            VStack(spacing: 0) {
                macToolbar
                detailBody
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .ignoresSafeArea(edges: .top)
        .overlay(alignment: .bottom) { playerBar }
    }

    private var macToolbar: some View {
        HStack(spacing: 16) {
            breadcrumb
            Spacer(minLength: 8)
            if model.showsHistoryActions {
                Picker("History", selection: Binding(
                    get: { library.showsAllHistory }, set: { value in
                        Task { await library.setShowsAllHistory(value) }
                    }
                )) {
                    Text("Played").tag(false)
                    Text("All").tag(true)
                }
                .labelsHidden()
                .fixedSize()
                Button("Clear") { model.clearHistoryConfirm = true }
                    .buttonStyle(.plain)
                    .font(.system(size: 12))
                    .disabled(library.showsAllHistory && library.history.isEmpty)
            }
            toolbarActions
        }
        .padding(.leading, 18)
        .padding(.trailing, 7)
        .frame(height: MacShellMetrics.headerHeight)
    }
    #endif

    @ViewBuilder
    private var playerBar: some View {
        if let playback = services.playback, playback.current != nil {
            PlayerBarView(
                playback: playback,
                artworkURL: artworkURL(for: playback.current?.feedKey),
                publishedAt: publishedAt(for: playback.current)
            )
            #if os(macOS)
            .padding(.leading, 153)
            .padding(.trailing, 16)
            .padding(.bottom, 16)
            #else
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
            #endif
        }
    }

    #if !os(macOS)
    private var librarySplit: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 260)
        } detail: {
            detailBody
                .toolbar {
                    ToolbarItem(placement: .navigation) {
                        breadcrumb
                    }
                    ToolbarItemGroup(placement: .primaryAction) {
                        toolbarActions
                    }
                    if model.showsHistoryActions {
                        ToolbarItem(placement: .destructiveAction) {
                            Button("Clear") { model.clearHistoryConfirm = true }
                                .disabled(library.showsAllHistory && library.history.isEmpty)
                        }
                    }
                }
        }
        .toolbar(removing: .sidebarToggle)
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            VStack(spacing: 4) {
                sidebarRow(
                    "Queue",
                    systemImage: "music.note.list",
                    selected: isSelected(.queue)
                ) { model.select(.queue) }

                libraryRow

                sidebarRow(
                    "Storage",
                    systemImage: "externaldrive",
                    selected: isSelected(.downloads)
                ) { model.select(.downloads) }

                sidebarRow(
                    "Favorite",
                    systemImage: "star",
                    selected: isSelected(.favorites)
                ) { model.select(.favorites) }
            }
            .padding(.horizontal, 8)
            .padding(.top, 4)

            Spacer(minLength: 0)

            settingsRow
                .padding(.horizontal, 8)
                .padding(.bottom, 12)
        }
    }

    private var libraryRow: some View {
        HStack(spacing: 0) {
            Button { model.select(.library) } label: {
                HStack(spacing: 6) {
                    Image(systemName: "square.grid.2x2")
                        .frame(width: 16)
                    Text("Library")
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(libraryHighlighted ? .isSelected : [])

            Button(action: model.showAddPodcast) {
                Image(systemName: "plus")
                    .frame(width: 16, height: 16)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Add Podcast")
            .accessibilityLabel(String(localized: "Add Podcast"))
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(.primary)
        .padding(8)
        .background(libraryHighlighted ? Color.primary.opacity(0.06) : Color.clear, in: Capsule())
    }

    private var settingsRow: some View {
        sidebarRow("Settings", systemImage: "gearshape", selected: isSelected(.settings)) {
            model.select(.settings)
        }
    }

    private func sidebarRow(
        _ title: LocalizedStringKey,
        systemImage: String,
        selected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            sidebarLabel(title, systemImage: systemImage)
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(selected ? Color.primary.opacity(0.06) : Color.clear, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func sidebarLabel(_ title: LocalizedStringKey, systemImage: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: systemImage)
                .frame(width: 16)
            Text(title)
            Spacer(minLength: 0)
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(.primary)
    }

    private var libraryHighlighted: Bool {
        model.sidebarSelection == .library
    }

    private func isSelected(_ selection: LibrarySidebarSelection) -> Bool {
        library.selection == selection
    }
    #endif

    private var breadcrumb: some View {
        BreadcrumbView(segments: breadcrumbSegments)
    }

    private var breadcrumbSegments: [BreadcrumbSegment] {
        if model.showingSearch {
            return [BreadcrumbSegment(id: "search", title: String(localized: "Search"))]
        }
        if model.detailEpisode != nil {
            return [
                BreadcrumbSegment(id: "parent", title: detailParentTitle) {
                    model.dismissEpisode()
                },
                BreadcrumbSegment(id: "episode", title: String(localized: "Episode Detail")),
            ]
        }
        if library.selection == .latestEpisodes {
            return [
                BreadcrumbSegment(id: "library", title: String(localized: "Library")) { model.select(.library) },
                BreadcrumbSegment(id: "latest", title: String(localized: "Latest Episodes")),
            ]
        }
        if case .subscription = library.selection {
            let title = library.selectedSubscription?.feed?.title
                ?? String(localized: "Podcast Detail")
            return [
                BreadcrumbSegment(
                    id: "library", title: model.podcastHasSearchParent ? String(localized: "Search") : String(localized: "Library")
                ) {
                    if model.podcastHasSearchParent { model.returnToSearch() }
                    else { model.select(.library) }
                },
                BreadcrumbSegment(id: "podcast", title: title),
            ]
        }
        return [BreadcrumbSegment(id: "section", title: sectionTitle)]
    }

    @ViewBuilder
    private var toolbarActions: some View {
        #if os(macOS)
        HStack(spacing: 16) {
            toolbarActionButtons
        }
        .padding(4)
        #else
        toolbarActionButtons
        #endif
    }

    @ViewBuilder
    private var toolbarActionButtons: some View {
        if let playback = services.playback {
            rateMenu(playback)
            sleepMenu(playback)
        }
        RoutePickerButton()
        Button(action: model.openSearch) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13))
        }
        .buttonStyle(.plain)
        .foregroundStyle(model.showingSearch ? Color.accentColor : Color.primary)
        .keyboardShortcut("f", modifiers: .command)
        .help("Search")
        .accessibilityLabel(String(localized: "Search"))
    }

    private func rateMenu(_ playback: PlaybackController) -> some View {
        Menu {
            ForEach(PlaybackRateOption.allCases, id: \.rawValue) { option in
                Button("×\(String(format: "%g", option.rawValue))") {
                    playback.setRate(option.rawValue)
                }
            }
        } label: {
            Text("x\(String(format: "%g", playback.rate))")
                .font(.system(size: 12))
                .foregroundStyle(.primary)
        }
        .modifier(BorderlessMenuModifier())
        .accessibilityLabel(String(localized: "Playback speed"))
    }

    private func sleepMenu(_ playback: PlaybackController) -> some View {
        Menu {
            Button("Off") { playback.sleepTimer.setMode(.off) }
            ForEach(SleepTimerMode.presets, id: \.self) { mode in
                switch mode {
                case .minutes(let count):
                    Button("\(count) min") { playback.sleepTimer.setMode(mode) }
                case .endOfEpisode:
                    Button("End of Episode") { playback.sleepTimer.setMode(mode) }
                case .off:
                    EmptyView()
                }
            }
        } label: {
            Image(systemName: "moon.zzz")
                .font(.system(size: 13))
                .foregroundStyle(sleepIsActive(playback) ? Color.accentColor : Color.primary)
        }
        .modifier(BorderlessMenuModifier())
        .accessibilityLabel(String(localized: "Sleep timer"))
    }

    private func sleepIsActive(_ playback: PlaybackController) -> Bool {
        if case .off = playback.sleepTimer.state.mode { return false }
        return true
    }

    @ViewBuilder
    private var detailBody: some View {
        Group {
            if model.showingSearch {
                searchView
            } else if let episode = model.detailEpisode {
                EpisodeDetailView(
                    episode: episode,
                    podcastTitle: podcastTitle(for: episode.feedKey),
                    artworkURL: artworkURL(for: episode.feedKey),
                    onOpenPodcast: {
                        Task { await model.openPodcast(episode.feedKey) }
                    }
                ) {
                    episodeDetailActions(episode)
                }
                .task(id: "\(episode.compositeKey)-\(services.libraryRevision)") {
                    await model.updateDetailProgress(using: services)
                }
            } else {
                switch library.selection {
                case .search:
                    searchView
                case .queue:
                    queueDetail
                case .continueListening:
                    activityDetail(.continueListening)
                case .latestEpisodes:
                    activityDetail(.latestEpisodes)
                case .favorites:
                    favoritesDetail
                case .history:
                    historyDetail
                        .task(id: services.libraryRevision) { await library.loadHistory(reset: true) }
                case .downloads:
                    DownloadsView(services: services)
                case .settings:
                    #if os(macOS)
                    // macOS settings live in the Settings scene; keep queue as fallback.
                    queueDetail
                    #else
                    SettingsView(services: services)
                    #endif
                case .library:
                    libraryHome
                case .subscription:
                    subscriptionDetail
                case nil:
                    queueDetail
                }
            }
        }
        .safeAreaPadding(.bottom, reservesPlayerSpace ? 84 : 0)
    }

    private var searchView: some View {
        SearchView(
            services: services,
            searchService: model.searchService,
            onOpen: { hit in
                guard model.showingSearch, model.searchSelectedHitID == hit.id else { return }
                switch hit.kind {
                case .podcast:
                    await model.openPodcast(hit.feedKey)
                case .episode:
                    guard let key = hit.episodeKey,
                          let episode = try? await services.episode(feedKey: hit.feedKey, episodeKey: key),
                          model.showingSearch, model.searchSelectedHitID == hit.id else { return }
                    model.presentEpisode(episode)
                }
            },
            onClose: { Task { await model.closeSearch() } },
            focusRevision: model.searchFocusRevision,
            query: $model.searchQuery,
            selectedHitID: $model.searchSelectedHitID
        )
    }

    private var reservesPlayerSpace: Bool {
        services.playback?.current != nil
    }

    private var libraryHome: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Button("Latest Episodes") { model.select(.latestEpisodes) }
                    .disabled(library.activeSubscriptions.isEmpty)
                Button("Refresh All") { services.refreshAll() }
                    .disabled(services.refreshCoordinator?.isRefreshingAll == true)
                if services.refreshCoordinator?.isRefreshingAll == true {
                    ProgressView().controlSize(.small)
                } else if let outcomes = services.refreshCoordinator?.lastManualOutcomes {
                    let successes = outcomes.filter { $0.phase == .succeeded }.count
                    let failures = outcomes.filter { if case .failed = $0.phase { true } else { false } }.count
                    let newEpisodes = outcomes.reduce(0) { $0 + $1.newEpisodes }
                    let deferred = outcomes.compactMap { outcome -> Date? in
                        if case .deferred(let date) = outcome.phase { return date }
                        return nil
                    }
                    Text("\(newEpisodes) new episodes, \(successes) refreshed, \(failures) failed")
                        .foregroundStyle(.secondary)
                    if let nextRetry = deferred.min() {
                        Text("\(deferred.count) waiting. Next retry after \(nextRetry.formatted()).")
                            .foregroundStyle(.secondary)
                    }
                } else if let error = services.refreshCoordinator?.lastGlobalError {
                    Text(UserFacingText.message(error)).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 16)
            .font(.caption)
            Group {
                if library.activeSubscriptions.isEmpty && library.cancelledSubscriptions.isEmpty {
                    ContentUnavailableView(
                        "No Podcasts",
                        systemImage: "square.grid.2x2",
                        description: Text("Add an RSS feed to start building your library.")
                    )
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 12) {
                            librarySection(library.activeSubscriptions)
                            if !library.cancelledSubscriptions.isEmpty {
                                Text("Cancelled")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(.secondary)
                                    .padding(.leading, PodcastLibraryMetrics.dividerInset)
                                librarySection(library.cancelledSubscriptions)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 4)
                        .padding(.bottom, 8)
                    }
                }
            }
            }
    }

    private func librarySection(_ items: [SubscriptionSnapshot]) -> some View {
        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
            podcastRow(item)
            if index < items.count - 1 {
                Rectangle()
                    .fill(Color.primary.opacity(0.08))
                    .frame(height: 0.5)
                    .padding(.leading, PodcastLibraryMetrics.dividerInset)
            }
        }
    }

    private func podcastRow(_ item: SubscriptionSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            PodcastLibraryRow(
                title: item.feed?.title ?? item.feedKey.rawValue,
                summary: item.feed?.summary,
                artworkURL: item.feed?.artworkURL,
                onOpen: {
                    Task { await model.openPodcast(item.feedKey) }
                }
            ) {
                podcastActions(item)
            }
            .contextMenu { podcastActions(item) }
            if item.status == .active {
                RecentPodcastEpisodes(services: services, feedKey: item.feedKey) { episode in
                    model.presentEpisode(episode)
                }
                .padding(.leading, PodcastLibraryMetrics.dividerInset)
            }
        }
    }

    @ViewBuilder
    private func podcastActions(_ item: SubscriptionSnapshot) -> some View {
        if item.status == .active {
            Button("Refresh") { services.refresh(feedKey: item.feedKey) }
            Button("Unsubscribe…") { library.podcastConfirmation = .unsubscribe(item.feedKey) }
        } else {
            Button("Resubscribe") { Task { await library.resubscribe(feedKey: item.feedKey) } }
        }
        #if os(macOS)
        if let url = item.feed?.canonicalURL {
            Button("Copy RSS Link") { MacClipboard.copy(url.absoluteString) }
        }
        #endif
        Button("Delete Podcast and Data…", role: .destructive) {
            library.podcastConfirmation = .delete(item.feedKey)
        }
    }

    private func artworkURL(for feedKey: FeedKey?) -> String? {
        guard let feedKey else { return nil }
        return (library.activeSubscriptions + library.cancelledSubscriptions)
            .first { $0.feedKey == feedKey }?
            .feed?
            .artworkURL
    }

    private func podcastTitle(for feedKey: FeedKey) -> String? {
        (library.activeSubscriptions + library.cancelledSubscriptions)
            .first { $0.feedKey == feedKey }?
            .feed?
            .title
    }

    private func publishedAt(for identity: EpisodePlaybackIdentity?) -> Date? {
        guard let identity else { return nil }
        return library.cachedEpisode(feedKey: identity.feedKey, episodeKey: identity.episodeKey)?.pubDate
    }

    private func isPlaying(_ feedKey: FeedKey, episodeKey: EpisodeKey) -> Bool {
        guard let playback = services.playback, let current = playback.current,
              current.feedKey == feedKey, current.episodeKey == episodeKey else { return false }
        return playback.status == .playing || playback.status == .buffering || playback.status == .loading
    }

    private var sectionTitle: String {
        switch library.selection {
        case .queue, nil: return String(localized: "Queue")
        case .library: return String(localized: "Library")
        case .continueListening: return String(localized: "Continue Listening")
        case .latestEpisodes: return String(localized: "Latest Episodes")
        case .favorites: return String(localized: "Favorite")
        case .downloads: return String(localized: "Downloads")
        case .search: return String(localized: "Search")
        case .history: return String(localized: "History")
        case .settings: return String(localized: "Settings")
        case .subscription:
            return library.selectedSubscription?.feed?.title ?? String(localized: "Episodes")
        }
    }

    private var detailParentTitle: String {
        model.episodeHasSearchParent ? String(localized: "Search") : sectionTitle
    }

    private func resolvedEpisode(
        feedKey: FeedKey,
        episodeKey: EpisodeKey,
        title: String,
        enclosureURL: String?,
        durationMs: Int?,
        pubDate: Date? = nil
    ) -> EpisodeSnapshot {
        if let cached = library.cachedEpisode(feedKey: feedKey, episodeKey: episodeKey) {
            return cached
        }
        return EpisodeSnapshot(
            feedKey: feedKey,
            episodeKey: episodeKey,
            title: title,
            pubDate: pubDate,
            durationMs: durationMs,
            enclosureURL: enclosureURL
        )
    }

    private var queueDetail: some View {
        List {
            if library.queue.isEmpty {
                Text("Queue is empty")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(library.queue) { item in
                    let episode = resolvedEpisode(
                        feedKey: item.feedKey,
                        episodeKey: item.episodeKey,
                        title: item.title,
                        enclosureURL: item.enclosureURL,
                        durationMs: item.durationMs
                    )
                    episodeRow(episode, fallbackDate: nil, queuedItem: true)
                }
                .onMove { indices, offset in
                    Task {
                        try? await services.queueRepository?.move(fromOffsets: indices, toOffset: offset)
                        services.queueRevision &+= 1
                    }
                }
                .onDelete { indexSet in
                    let items = indexSet.compactMap { library.queue.indices.contains($0) ? library.queue[$0] : nil }
                    Task {
                        for item in items {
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
        .scrollContentBackground(.hidden)
    }

    private func activityDetail(_ destination: LibrarySidebarSelection) -> some View {
        List {
            if let error = library.activityError {
                Text(error).foregroundStyle(.secondary)
                Button("Retry") { Task { await library.loadActivity(for: destination, reset: true) } }
            }
            if library.activity.isEmpty, !library.isLoadingActivity, library.activityError == nil {
                if destination == .continueListening {
                    Text("No episodes in progress")
                        .foregroundStyle(.secondary)
                    Button("Browse Library") { model.select(.library) }
                } else {
                    Text("No new episodes")
                        .foregroundStyle(.secondary)
                }
            }
            ForEach(library.activity) { item in
                episodeRow(item.episode, listeningProgress: item.progress)
            }
            if library.isLoadingActivity, library.activity.isEmpty {
                ProgressView().controlSize(.small)
            } else if library.hasMoreActivity {
                Button("Load More") { Task { await library.loadActivity(for: destination, reset: false) } }
                    .disabled(library.isLoadingActivity)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .task(id: "\(services.libraryRevision)-\(destination == .continueListening ? services.playback?.progressRevision ?? 0 : 0)") {
            await library.loadActivity(for: destination, reset: true)
        }
    }

    private var favoritesDetail: some View {
        List {
            if library.favorites.isEmpty {
                Text("No favorites")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(library.favorites) { item in
                    let episode = resolvedEpisode(
                        feedKey: item.feedKey,
                        episodeKey: item.episodeKey,
                        title: item.title,
                        enclosureURL: item.enclosureURL,
                        durationMs: item.durationMs
                    )
                    episodeRow(episode, fallbackDate: item.favoritedAt)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }

    private var historyDetail: some View {
        List {
            if let error = library.historyError {
                Text(error).foregroundStyle(.secondary)
                Button("Retry") { Task { await library.loadHistory(reset: true) } }
            }
            if library.history.isEmpty && !library.isLoadingHistory && library.historyError == nil {
                Text("No listening history")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(library.history) { item in
                    let episode = resolvedEpisode(
                        feedKey: item.feedKey,
                        episodeKey: item.episodeKey,
                        title: item.title,
                        enclosureURL: item.enclosureURL,
                        durationMs: item.durationMs
                    )
                    episodeRow(episode, fallbackDate: item.lastListenedAt)
                }
            }
            if library.isLoadingHistory {
                ProgressView().controlSize(.small)
            } else if library.historyNextOffset != nil {
                Button("Load More") { Task { await library.loadHistory(reset: false) } }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }

    @ViewBuilder
    private var subscriptionDetail: some View {
        if library.selectedFeedKey == nil {
            ContentUnavailableView("Select a Podcast", systemImage: "headphones")
        } else {
            VStack(spacing: 0) {
                if let sub = library.selectedSubscription {
                    podcastTools(sub)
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
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                        .onAppear {
                            Task { await library.loadMoreEpisodes() }
                        }
                    }
                }
                .listStyle(.plain)
        .scrollContentBackground(.hidden)
            }
        }
    }

    @ViewBuilder
    private func podcastTools(_ sub: SubscriptionSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if case .deferred(let date) = services.refreshCoordinator?.perFeedPhase[sub.feedKey.rawValue] {
                Label("Try again after \(date.formatted()).", systemImage: "clock")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if let failure = sub.lastRefreshError {
                Label(UserFacingText.message(failure), systemImage: "exclamationmark.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let errorMessage = library.errorMessage {
                HStack {
                    Text(errorMessage).foregroundStyle(.red)
                    Button("Retry") { Task { await library.retryEpisodes() } }
                }
                .font(.caption)
            }
            HStack(spacing: 12) {
                if sub.status == .active {
                    Button("Refresh") { services.refresh(feedKey: sub.feedKey) }
                    Button("Select Episodes to Download…") { downloadPodcast = sub }
                    Button("Unsubscribe…") { library.podcastConfirmation = .unsubscribe(sub.feedKey) }
                } else {
                    Button("Resubscribe") { Task { await library.resubscribe(feedKey: sub.feedKey) } }
                }
                Menu("More") {
                    Button("Delete Podcast and Data…", role: .destructive) {
                        library.podcastConfirmation = .delete(sub.feedKey)
                    }
                }
            }
            .buttonStyle(.borderless)
            .font(.caption)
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
            .font(.caption)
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
                        Text(limit.displayLabel).tag(limit)
                    }
                }
                .pickerStyle(.menu)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private func episodeRow(
        _ episode: EpisodeSnapshot, fallbackDate: Date? = nil, queuedItem: Bool = false,
        listeningProgress: EpisodeStateSnapshot? = nil
    ) -> some View {
        let episodeID = episode.compositeKey
        EpisodeFeedRow(
            title: episode.title,
            summary: episode.summary,
            pubDate: episode.pubDate ?? fallbackDate,
            durationMs: episode.durationMs,
            artworkURL: artworkURL(for: episode.feedKey),
            isPlaying: isPlaying(episode.feedKey, episodeKey: episode.episodeKey),
            playEnabled: canPlay(episode),
            progressLabel: listeningProgress.map { remainingTime(for: $0, episode: episode) },
            download: EpisodeDownloadIndicator(coordinator: services.downloadCoordinator, id: episodeID),
            onPlay: { togglePlayback(for: episode) },
            onOpen: { model.presentEpisode(episode) }
        ) {
            Button("Details") { model.presentEpisode(episode) }
            episodeActions(episode, queuedItem: queuedItem, isDetail: false)
        }
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
        .accessibilityHint("Double tap to open episode details")
    }

    private func remainingTime(for state: EpisodeStateSnapshot, episode: EpisodeSnapshot) -> String {
        if let duration = episode.durationMs ?? state.durationMs {
            let remaining = PlaybackFormatting.shortDurationLabel(max(0, duration - state.positionMs))
            return String(localized: "\(remaining) left")
        }
        let elapsed = PlaybackFormatting.shortDurationLabel(state.positionMs)
        return String(localized: "\(elapsed) listened")
    }

    private func isDownloaded(_ episode: EpisodeSnapshot) -> Bool {
        services.downloadCoordinator?.assets.contains { $0.id == episode.compositeKey && $0.isValid } == true
    }

    private func canPlay(_ episode: EpisodeSnapshot) -> Bool {
        episode.enclosureURL != nil || isDownloaded(episode)
    }

    private func togglePlayback(for episode: EpisodeSnapshot) {
        if let playback = services.playback, playback.current?.id == episode.compositeKey {
            playback.togglePlayPause()
        } else {
            Task { await services.playEpisode(episode) }
        }
    }

    private func episodeDetailActions(_ episode: EpisodeSnapshot) -> some View {
        let active = isPlaying(episode.feedKey, episodeKey: episode.episodeKey)
        let isCurrent = services.playback?.current?.id == episode.compositeKey
        let hasProgress = (model.detailProgress?.positionMs ?? 0) > 0 && model.detailProgress?.isCompleted == false
        let isFavorite = library.favorites.contains { $0.id == episode.compositeKey }
        let downloaded = isDownloaded(episode)
        let title: LocalizedStringKey
        let symbol: String
        if active {
            title = "Pause"
            symbol = "pause.fill"
        } else if isCurrent, case .failed = services.playback?.status {
            title = "Retry Playback"
            symbol = "arrow.clockwise"
        } else {
            title = hasProgress ? "Resume" : "Play"
            symbol = "play.fill"
        }
        return HStack {
            Button { togglePlayback(for: episode) } label: {
                Label(title, systemImage: symbol)
            }
            .buttonStyle(.borderedProminent)
            .disabled(!canPlay(episode))

            Button {
                Task { await services.toggleFavorite(episode) }
            } label: {
                Label(isFavorite ? "Remove Favorite" : "Favorite", systemImage: isFavorite ? "star.fill" : "star")
            }
            .labelStyle(.iconOnly)
            .help(isFavorite ? "Remove Favorite" : "Favorite")

            if episode.enclosureURL != nil || downloaded {
                Button {
                    Task {
                        if downloaded { await services.removeEpisodeDownload(episode) }
                        else { await services.download(episode) }
                    }
                } label: {
                    Label(downloaded ? "Remove Download" : "Download", systemImage: downloaded ? "arrow.down.circle.fill" : "arrow.down.circle")
                }
                .labelStyle(.iconOnly)
                .help(downloaded ? "Remove Download" : "Download")
            }

            Menu("More") {
                episodeActions(
                    episode, queuedItem: library.queue.contains { $0.id == episode.compositeKey }, isDetail: true
                )
            }
        }
        .padding(.vertical, 6)
    }

    @ViewBuilder
    private func episodeActions(_ episode: EpisodeSnapshot, queuedItem: Bool, isDetail: Bool) -> some View {
        let isFavorite = library.favorites.contains { $0.id == episode.compositeKey }
        let isCompleted = isDetail
            ? model.detailProgress?.isCompleted == true
            : library.completedIDs.contains(episode.compositeKey)
        CopyEpisodeLinkButton(link: episode.link)
        if canPlay(episode) {
            if !isDetail {
                Button("Play Now") { Task { await services.playEpisode(episode) } }
            }
            Button("Play Next") { Task { await services.playNext(episode) } }
            if !queuedItem {
                Button("Add to End") { Task { await services.addToEnd(episode) } }
            }
        }
        if queuedItem {
            Button("Remove from Queue", role: .destructive) {
                Task { await services.removeFromQueue(feedKey: episode.feedKey, episodeKey: episode.episodeKey) }
            }
        }
        if !isDetail {
            if isDownloaded(episode) {
                Button("Remove Download", role: .destructive) {
                    Task { await services.removeEpisodeDownload(episode) }
                }
            } else if episode.enclosureURL != nil {
                Button("Download") { Task { await services.download(episode) } }
            }
            Button(isFavorite ? "Remove Favorite" : "Favorite") {
                Task { await services.toggleFavorite(episode) }
            }
        }
        Button(isCompleted ? "Mark Unplayed" : "Mark Played") {
            Task { await services.markEpisode(episode, completed: !isCompleted) }
        }
    }
}

private struct RecentPodcastEpisodes: View {
    let services: ApplicationServices
    let feedKey: FeedKey
    let onOpen: (EpisodeSnapshot) -> Void
    @State private var episodes: [EpisodeSnapshot] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(episodes) { episode in
                HStack(spacing: 8) {
                    Button {
                        Task { await services.playEpisode(episode) }
                    } label: {
                        Image(systemName: "play.circle")
                    }
                    .accessibilityLabel(Text("Play \(episode.title)"))
                    Button(episode.title) { onOpen(episode) }
                        .lineLimit(1)
                }
                .buttonStyle(.plain)
                .font(.caption)
            }
        }
        .task(id: services.libraryRevision) {
            let page = try? await services.subscriptionRepository?.listEpisodes(feedKey: feedKey, limit: 3, offset: 0)
            if !Task.isCancelled { episodes = page ?? [] }
        }
    }
}

private struct BorderlessMenuModifier: ViewModifier {
    func body(content: Content) -> some View {
        #if os(macOS)
        content
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        #else
        content
        #endif
    }
}

struct StoreRecoveryView: View {
    let message: String
    let onRetry: () -> Void
    var onResetLibrary: (() -> Void)?

    var body: some View {
        ContentUnavailableView {
            Label("Library Unavailable", systemImage: "externaldrive.badge.exclamationmark")
        } description: {
            Text(message)
            Text("The library was not deleted. You can retry opening it, or reset to a new empty library.")
        } actions: {
            Button("Retry", action: onRetry)
                .keyboardShortcut(.defaultAction)
            if let onResetLibrary {
                Button("Reset Library", role: .destructive, action: onResetLibrary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }
}
