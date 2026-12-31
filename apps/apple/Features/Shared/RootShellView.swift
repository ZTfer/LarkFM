import LarkFMCore
import LarkFMInfrastructure
import SwiftUI

#if os(macOS)
extension FocusedValues {
    @Entry var openLibrarySearch: (() -> Void)?
}
#endif

struct RootShellView: View {
    @Bindable var services: ApplicationServices
    @State private var model: RootShellViewModel
    @State private var storageMode: StorageMode = .episodes
    @State private var downloadPodcast: SubscriptionSnapshot?
    @State private var downloadRemovalError: String?
    @State private var refreshFeedbackDismissed = false
    @State private var visiblePodcast: FeedKey?
    @State private var playerEpisode: EpisodeSnapshot?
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
                    .accessibilityIdentifier("larkfm.shell.loading")
            case .ready:
                libraryChrome
            case .unavailable(let message):
                StoreRecoveryView(
                    message: UserFacingText.message(message),
                    onRetry: { services.retryOpenStore() },
                    onResetLibrary: { Task { await services.resetLibraryAndReopen() } }
                )
            }
        }
        #if os(macOS)
        .focusedSceneValue(\.openLibrarySearch, model.openSearch)
        #endif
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
        .task(id: services.playback?.current?.id) {
            guard let current = services.playback?.current else {
                playerEpisode = nil
                return
            }
            let episode = try? await services.episode(feedKey: current.feedKey, episodeKey: current.episodeKey)
            guard !Task.isCancelled, services.playback?.current?.id == current.id else { return }
            playerEpisode = episode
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
        .alert("Could Not Remove Download", isPresented: Binding(
            get: { downloadRemovalError != nil },
            set: { if !$0 { downloadRemovalError = nil } }
        )) {
            Button("OK") { downloadRemovalError = nil }
        } message: {
            Text(downloadRemovalError ?? "")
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
        EmptyView()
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
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !showsLibraryDesign { playerBar }
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if showsLibraryDesign { playerBar }
        }
        .ignoresSafeArea(edges: .top)
    }

    private var macToolbar: some View {
        HStack(spacing: 16) {
            if !model.showingSearch, model.detailEpisode == nil, library.selection == .library {
                libraryActions
            } else {
                breadcrumb
            }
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
                artworkURL: playerMetadata(for: playback.current)?.artworkURL ?? artworkURL(for: playback.current?.feedKey),
                publishedAt: playerMetadata(for: playback.current)?.pubDate,
                compact: showsLibraryDesign
            )
            #if os(macOS)
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
            #else
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
            #endif
        }
    }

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
            return [
                BreadcrumbSegment(
                    id: "library", title: model.podcastHasSearchParent ? String(localized: "Search") : String(localized: "Library")
                ) {
                    if model.podcastHasSearchParent { model.returnToSearch() }
                    else { model.select(.library) }
                },
                BreadcrumbSegment(id: "podcast", title: String(localized: "Podcast Detail")),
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
        .help("Search")
        .accessibilityLabel(String(localized: "Search"))
        .accessibilityIdentifier("larkfm.shell.search")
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
        .accessibilityIdentifier("larkfm.player.rate")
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
        .accessibilityIdentifier("larkfm.player.sleep")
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
                    artworkURL: episode.artworkURL ?? artworkURL(for: episode.feedKey),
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
                    DownloadsView(
                        services: services,
                        subscriptions: library.activeSubscriptions + library.cancelledSubscriptions,
                        mode: $storageMode,
                        onOpen: model.presentEpisode
                    )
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
        .safeAreaPadding(.bottom, reservesPlayerSpace && !showsLibraryDesign ? 84 : 0)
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

    private var showsLibraryDesign: Bool {
        guard !model.showingSearch, model.detailEpisode == nil else { return false }
        switch library.selection {
        case .library, .subscription, .downloads: return true
        default: return false
        }
    }

    private var libraryScrollBottom: CGFloat { reservesPlayerSpace ? 88 : 12 }

    private var libraryActions: some View {
        Menu {
            Button("Add Podcast", action: model.showAddPodcast)
            Button("Latest Episodes") { model.select(.latestEpisodes) }
                .disabled(library.activeSubscriptions.isEmpty)
            Button("Refresh All") { services.refreshAll() }
                .disabled(library.activeSubscriptions.isEmpty || services.refreshCoordinator?.isRefreshingAll == true)
                .accessibilityIdentifier("larkfm.library.refreshAll")
        } label: {
            Text("Library")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.primary)
        }
        .modifier(BorderlessMenuModifier())
        .accessibilityLabel(Text("Library Actions"))
        .accessibilityIdentifier("larkfm.library.actions")
        .help("Library Actions")
    }

    private var libraryHome: some View {
        VStack(spacing: 0) {
            libraryRefreshFeedback
            if let error = library.subscriptionsError {
                libraryError(error) { Task { await library.reload() } }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 4)
            }
            if library.activeSubscriptions.isEmpty && library.cancelledSubscriptions.isEmpty {
                if library.isLoadingSubscriptions {
                    ProgressView("Loading Podcasts…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if library.subscriptionsError == nil {
                    ContentUnavailableView {
                        Label("No Podcasts", systemImage: "square.grid.2x2")
                    } description: {
                        Text("Add an RSS feed to start building your library.")
                    } actions: {
                        Button("Add Podcast", action: model.showAddPodcast)
                            .accessibilityIdentifier("larkfm.library.add")
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityIdentifier("larkfm.library.empty")
                } else {
                    Spacer()
                }
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        librarySection(library.activeSubscriptions)
                        if !library.cancelledSubscriptions.isEmpty {
                            Text("Cancelled")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.secondary)
                                .accessibilityAddTraits(.isHeader)
                            librarySection(library.cancelledSubscriptions)
                        }
                    }
                    .scrollTargetLayout()
                    .padding(.horizontal, 16)
                    .padding(.top, 4)
                }
                .scrollPosition(id: $visiblePodcast, anchor: .top)
                .contentMargins(.bottom, libraryScrollBottom, for: .scrollContent)
                .accessibilityIdentifier("larkfm.library.list")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("larkfm.library.root")
        .onChange(of: services.refreshCoordinator?.isRefreshingAll, initial: true) { _, isRefreshing in
            if isRefreshing == true { refreshFeedbackDismissed = false }
        }
    }

    @ViewBuilder
    private var libraryRefreshFeedback: some View {
        if let coordinator = services.refreshCoordinator {
            if coordinator.isRefreshingAll {
                ProgressView("Refreshing Podcasts…")
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
                    .accessibilityIdentifier("larkfm.library.refreshing")
            } else if !refreshFeedbackDismissed {
                if let error = coordinator.lastGlobalError {
                    refreshFeedback { Text(UserFacingText.message(error)) }
                } else if let outcomes = coordinator.lastManualOutcomes, !outcomes.isEmpty {
                    let successes = outcomes.filter { $0.phase == .succeeded }.count
                    let failures = outcomes.filter { if case .failed = $0.phase { true } else { false } }.count
                    let newEpisodes = outcomes.reduce(0) { $0 + $1.newEpisodes }
                    let deferred = outcomes.compactMap { outcome -> Date? in
                        if case .deferred(let date) = outcome.phase { return date }
                        return nil
                    }
                    refreshFeedback {
                        Text("\(newEpisodes) new episodes, \(successes) refreshed, \(failures) failed")
                        if let nextRetry = deferred.min() {
                            Text("\(deferred.count) waiting. Next retry after \(nextRetry.formatted()).")
                        }
                    }
                }
            }
        }
    }

    private func refreshFeedback(@ViewBuilder text: () -> some View) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2, content: text)
            Spacer(minLength: 4)
            Button { refreshFeedbackDismissed = true } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Dismiss"))
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
        .accessibilityIdentifier("larkfm.library.feedback")
    }

    private func libraryError(_ error: String, retry: @escaping () -> Void) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Label(error, systemImage: "exclamationmark.circle")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Retry", action: retry)
        }
        .font(.caption)
    }

    private func librarySection(_ items: [SubscriptionSnapshot]) -> some View {
        ForEach(items) { item in
            VStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    podcastRow(item, isDetail: false)
                        .contextMenu { podcastActions(item, isDetail: false) }
                    podcastRefreshFeedback(item)
                        .padding(.leading, PodcastLibraryMetrics.dividerInset)
                }
                if item.id != items.last?.id {
                    libraryDivider.padding(.leading, PodcastLibraryMetrics.dividerInset)
                }
            }
            .id(item.id)
        }
    }

    private var libraryDivider: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.08))
            .frame(height: 0.5)
            .accessibilityHidden(true)
    }

    private func podcastRow(_ item: SubscriptionSnapshot, isDetail: Bool) -> some View {
        PodcastLibraryRow(
            title: item.feed?.title ?? item.feedKey.rawValue,
            metadata: item.status == .cancelled ? String(localized: "Cancelled")
                : library.publishingCadence(for: item.feedKey) ?? item.feed?.author,
            summary: item.feed?.summary,
            artworkURL: item.feed?.artworkURL,
            isUpdating: library.updatingPodcastKeys.contains(item.feedKey)
                || services.refreshCoordinator?.perFeedPhase[item.feedKey.rawValue] == .refreshing,
            onOpen: isDetail ? nil : { Task { await model.openPodcast(item.feedKey) } }
        ) {
            podcastActions(item, isDetail: isDetail)
        }
    }

    @ViewBuilder
    private func podcastActions(_ item: SubscriptionSnapshot, isDetail: Bool) -> some View {
        if !isDetail {
            Button("Details") { Task { await model.openPodcast(item.feedKey) } }
            Divider()
        }
        if item.status == .active {
            Button("Refresh") { services.refresh(feedKey: item.feedKey) }
                .disabled(services.refreshCoordinator?.perFeedPhase[item.feedKey.rawValue] == .refreshing)
                .accessibilityIdentifier("larkfm.subscriptions.refresh")
            Button("Select Episodes to Download…") { downloadPodcast = item }
                .accessibilityIdentifier("larkfm.subscriptions.batchDownload")
        } else {
            Button("Resubscribe") { Task { await library.resubscribe(feedKey: item.feedKey) } }
                .disabled(library.updatingPodcastKeys.contains(item.feedKey))
        }
        Menu("Auto-download new episodes") {
            Toggle("Auto-download new episodes", isOn: Binding(
                get: { item.autoDownloadEnabled },
                set: { enabled in
                    Task { await library.updateAutoDownload(for: item, enabled: enabled, limit: item.autoDownloadLimit) }
                }
            ))
            if item.autoDownloadEnabled {
                Picker("Limit", selection: Binding(
                    get: { item.autoDownloadLimit },
                    set: { limit in
                        Task { await library.updateAutoDownload(for: item, enabled: true, limit: limit) }
                    }
                )) {
                    ForEach(AutoDownloadLimit.allCases, id: \.rawValue) { limit in
                        Text(limit.displayLabel).tag(limit)
                    }
                }
            }
        }
        #if os(macOS)
        if let url = item.feed?.canonicalURL {
            Button("Copy RSS Link") { MacClipboard.copy(url.absoluteString) }
        }
        #endif
        Divider()
        if item.status == .active {
            Button("Unsubscribe…") { library.podcastConfirmation = .unsubscribe(item.feedKey) }
        }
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

    private func playerMetadata(for identity: EpisodePlaybackIdentity?) -> EpisodeSnapshot? {
        guard let identity else { return nil }
        return library.cachedEpisode(feedKey: identity.feedKey, episodeKey: identity.episodeKey)
            ?? (playerEpisode?.compositeKey == identity.id ? playerEpisode : nil)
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
        case .downloads: return String(localized: "Storage")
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

    @ViewBuilder
    private var queueAndFavoritesWarning: some View {
        if let error = library.queueAndFavoritesError {
            Text(error).foregroundStyle(.secondary)
            Button("Retry") { Task { await library.reload() } }
        }
    }

    private var queueDetail: some View {
        List {
            queueAndFavoritesWarning
            if library.queue.isEmpty, library.queueAndFavoritesError == nil {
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
        .task(id: "\(services.libraryRevision)-\(destination == .continueListening ? services.playback?.resumabilityRevision ?? 0 : 0)") {
            await library.loadActivity(for: destination, reset: true)
        }
    }

    private var favoritesDetail: some View {
        List {
            queueAndFavoritesWarning
            if library.favorites.isEmpty, library.queueAndFavoritesError == nil {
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

    private var subscriptionDetail: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let subscription = library.selectedSubscription {
                    VStack(alignment: .leading, spacing: 8) {
                        podcastRow(subscription, isDetail: true)
                        podcastRefreshFeedback(subscription)
                    }
                    .padding(.horizontal, 16)
                    libraryDivider
                }
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(library.episodes) { episode in
                        VStack(spacing: 12) {
                            episodeRow(episode, isPodcastDetail: true)
                            if episode.id != library.episodes.last?.id || library.hasMoreEpisodes {
                                libraryDivider
                            }
                        }
                    }
                    if let error = library.errorMessage {
                        libraryError(error) { Task { await library.retryEpisodes() } }
                    } else if library.isLoadingMoreEpisodes {
                        ProgressView(library.episodes.isEmpty
                            ? LocalizedStringKey("Loading Episodes…") : LocalizedStringKey("Loading More Episodes…"))
                            .controlSize(.small)
                            .frame(maxWidth: .infinity)
                    } else if library.episodes.isEmpty {
                        ContentUnavailableView("No Episodes", systemImage: "headphones")
                            .frame(maxWidth: .infinity)
                    } else if library.hasMoreEpisodes {
                        Button("Load More") { Task { await library.loadMoreEpisodes() } }
                            .frame(maxWidth: .infinity)
                    }
                }
                .padding(.horizontal, 16)
            }
            .padding(.top, 4)
        }
        .contentMargins(.bottom, libraryScrollBottom, for: .scrollContent)
        .id(library.selectedFeedKey)
    }

    @ViewBuilder
    private func podcastRefreshFeedback(_ subscription: SubscriptionSnapshot) -> some View {
        let phase = services.refreshCoordinator?.perFeedPhase[subscription.feedKey.rawValue]
        if subscription.status == .active {
            switch phase {
            case .deferred(let date):
                Label("Try again after \(date.formatted()).", systemImage: "clock")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            case .failed(let message):
                libraryError(UserFacingText.message(message)) { services.refresh(feedKey: subscription.feedKey) }
            case .succeeded, .refreshing:
                EmptyView()
            default:
                if let message = subscription.lastRefreshError {
                    libraryError(UserFacingText.message(message)) { services.refresh(feedKey: subscription.feedKey) }
                }
            }
        }
    }

    @ViewBuilder
    private func episodeRow(
        _ episode: EpisodeSnapshot, fallbackDate: Date? = nil, queuedItem: Bool = false,
        listeningProgress: EpisodeStateSnapshot? = nil, isPodcastDetail: Bool = false
    ) -> some View {
        let episodeID = episode.compositeKey
        EpisodeFeedRow(
            title: episode.title,
            summary: episode.summary,
            pubDate: episode.pubDate ?? fallbackDate,
            durationMs: episode.durationMs,
            artworkURL: episode.artworkURL ?? (isPodcastDetail ? nil : artworkURL(for: episode.feedKey)),
            playbackStatus: services.playback?.current?.id == episodeID ? services.playback?.status : nil,
            isPodcastDetail: isPodcastDetail,
            isCompleted: library.completedIDs.contains(episodeID),
            playEnabled: canPlay(episode),
            progressLabel: listeningProgress.map { remainingTime(for: $0, episode: episode) },
            download: EpisodeDownloadIndicator(coordinator: services.downloadCoordinator, id: episodeID),
            onPlay: { togglePlayback(for: episode) },
            onOpen: { model.presentEpisode(episode) }
        ) {
            Button("Details") { model.presentEpisode(episode) }
            episodeActions(
                episode,
                queuedItem: queuedItem || library.queue.contains { $0.id == episodeID },
                isDetail: false
            )
        }
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
    }

    private func remainingTime(for state: EpisodeStateSnapshot, episode: EpisodeSnapshot) -> String {
        let playback = services.playback
        let position = playback?.current?.id == episode.compositeKey ? playback?.positionMs ?? state.positionMs : state.positionMs
        if let duration = episode.durationMs ?? state.durationMs {
            let remaining = PlaybackFormatting.shortDurationLabel(max(0, duration - position))
            return String(localized: "\(remaining) left")
        }
        let elapsed = PlaybackFormatting.shortDurationLabel(position)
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
            .accessibilityIdentifier("larkfm.episode.detail.play")

            Button {
                Task { await services.toggleFavorite(episode) }
            } label: {
                Label(isFavorite ? "Remove Favorite" : "Favorite", systemImage: isFavorite ? "star.fill" : "star")
            }
            .labelStyle(.iconOnly)
            .help(isFavorite ? "Remove Favorite" : "Favorite")
            .accessibilityIdentifier("larkfm.episode.detail.favorite")

            if episode.enclosureURL != nil || downloaded {
                Button {
                    Task {
                        if downloaded { await removeEpisodeDownload(episode) }
                        else { await services.download(episode) }
                    }
                } label: {
                    Label(downloaded ? "Remove Download" : "Download", systemImage: downloaded ? "arrow.down.circle.fill" : "arrow.down.circle")
                }
                .labelStyle(.iconOnly)
                .help(downloaded ? "Remove Download" : "Download")
                .accessibilityIdentifier("larkfm.episode.detail.download")
            }

            Menu("More") {
                episodeActions(
                    episode, queuedItem: library.queue.contains { $0.id == episode.compositeKey }, isDetail: true
                )
            }
            .accessibilityIdentifier("larkfm.episode.detail.more")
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
            episodeDownloadActions(episode)
            Button(isFavorite ? "Remove Favorite" : "Favorite") {
                Task { await services.toggleFavorite(episode) }
            }
        }
        Button(isCompleted ? "Mark Unplayed" : "Mark Played") {
            Task { await services.markEpisode(episode, completed: !isCompleted) }
        }
    }

    private func removeEpisodeDownload(_ episode: EpisodeSnapshot) async {
        let report = await services.removeEpisodeDownload(episode)
        if report.skippedProtected > 0 {
            downloadRemovalError = String(localized: "This download is in use. Try again once playback or the transfer ends.")
        } else if let failure = report.failures.first {
            downloadRemovalError = UserFacingText.message(failure)
        }
    }

    @ViewBuilder
    private func episodeDownloadActions(_ episode: EpisodeSnapshot) -> some View {
        let coordinator = services.downloadCoordinator
        let status = coordinator?.jobs.first { $0.id == episode.compositeKey }?.status
        if isDownloaded(episode) {
            Button("Remove Download", role: .destructive) {
                Task { await removeEpisodeDownload(episode) }
            }
        } else if let coordinator, let status, status != .completed {
            switch status {
            case .pending, .downloading:
                Button("Pause Download") {
                    Task { await coordinator.pause(feedKey: episode.feedKey, episodeKey: episode.episodeKey) }
                }
            case .paused:
                Button("Resume Download") {
                    Task { await coordinator.resume(feedKey: episode.feedKey, episodeKey: episode.episodeKey) }
                }
            case .failed:
                Button("Retry Download") {
                    Task { await coordinator.retry(feedKey: episode.feedKey, episodeKey: episode.episodeKey) }
                }
            case .completed:
                EmptyView()
            }
            Button("Cancel Download", role: .destructive) {
                Task { await coordinator.cancel(feedKey: episode.feedKey, episodeKey: episode.episodeKey) }
            }
        } else if episode.enclosureURL != nil {
            Button("Download") { Task { await services.download(episode) } }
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
