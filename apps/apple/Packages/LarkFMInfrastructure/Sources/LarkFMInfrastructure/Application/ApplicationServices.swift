import Foundation
import LarkFMCore
import Observation

public enum ApplicationServicesPhase: Equatable, Sendable {
    case idle
    case loading
    case ready
    case unavailable(message: String)
}

/// App-scoped service root: persistence, playback, refresh, queue, library UX, downloads.
@MainActor
@Observable
public final class ApplicationServices {
    public private(set) var phase: ApplicationServicesPhase = .idle
    public private(set) var lastErrorMessage: String?

    public private(set) var subscriptionRepository: (any SubscriptionRepository)?
    public private(set) var playback: PlaybackController?
    public private(set) var refreshCoordinator: FeedRefreshCoordinator?
    public private(set) var queueRepository: (any QueueRepository)?
    public private(set) var favoriteRepository: (any FavoriteRepository)?
    public private(set) var historyRepository: (any ListeningHistoryRepository)?
    public private(set) var episodeStateRepository: (any EpisodeStateRepository)?
    public private(set) var downloadCoordinator: DownloadCoordinator?
    public private(set) var cleanupService: CleanupService?
    public private(set) var downloadFileStore: DownloadFileStore?
    public private(set) var authClient: (any AuthClient)?
    public private(set) var syncEngine: SyncEngine?
    public private(set) var syncScheduler: SyncScheduler?
    public private(set) var lastSyncResult: SyncResult?

    public private(set) var libraryProfileID = "local"
    public private(set) var isChangingAccount = false
    public private(set) var hasUnassignedLibrary = false
    public private(set) var searchHistoryDefaults: UserDefaults = .standard

    public var libraryRevision: UInt64 = 0
    public var queueRevision: UInt64 = 0
    public var downloadRevision: UInt64 = 0
    public var syncRevision: UInt64 = 0

    /// Visible to package tests for sync-map / download assertions.
    internal private(set) var store: PersistenceStore?
    private let nowPlaying = NowPlayingBridge()
    private var pendingPlayedCleanup: Set<EpisodePlaybackIdentity> = []
    private var removingFeeds: Set<FeedKey> = []
    private var activeLibraryWrites = 0
    private var libraryWriteWaiter: CheckedContinuation<Void, Never>?
    private let configurationFactory: @Sendable () throws -> PersistenceStoreConfiguration
    private let fetcherFactory: @Sendable () -> any FeedFetching
    private let downloadTransportFactory: @Sendable () -> any DownloadTransporting
    private let fileStoreFactory: @Sendable () throws -> DownloadFileStore
    public let cloudAccountsEnabled: Bool
    private let isolatesCloudLibraries: Bool
    private let playbackEngineFactory: @MainActor () -> any PlaybackEngine
    private static let legacyOwnerKey = "larkfm.legacyLibraryOwner"
    private let authFactory: @Sendable () -> any AuthClient

    public init(
        isolatesCloudLibraries: Bool = false,
        cloudAccountsEnabled: Bool = true,
        configurationFactory: @escaping @Sendable () throws -> PersistenceStoreConfiguration = {
            try PersistenceStoreConfiguration.applicationLibrary()
        },
        playbackEngineFactory: @escaping @MainActor () -> any PlaybackEngine = { AVPlayerEngine() },
        fetcherFactory: @escaping @Sendable () -> any FeedFetching = {
            URLSessionFeedFetcher()
        },
        downloadTransportFactory: @escaping @Sendable () -> any DownloadTransporting = {
            URLSessionDownloadTransport()
        },
        fileStoreFactory: @escaping @Sendable () throws -> DownloadFileStore = {
            try DownloadFileStore.applicationSupportRoot()
        },
        authFactory: @escaping @Sendable () -> any AuthClient = {
            HTTPAuthClient(
                config: SupabaseConfig.load(),
                store: KeychainSessionStore()
            )
        }
    ) {
        self.isolatesCloudLibraries = isolatesCloudLibraries
        self.cloudAccountsEnabled = cloudAccountsEnabled
        self.playbackEngineFactory = playbackEngineFactory
        self.configurationFactory = configurationFactory
        self.fetcherFactory = fetcherFactory
        self.downloadTransportFactory = downloadTransportFactory
        self.fileStoreFactory = fileStoreFactory
        self.authFactory = authFactory
    }

    public func bootstrap() {
        guard !isChangingAccount else { return }
        if !cloudAccountsEnabled {
            libraryProfileID = "local"
            if isolatesCloudLibraries {
                phase = .loading
                isChangingAccount = true
                Task {
                    defer { self.isChangingAccount = false }
                    await self.assignLegacyLibraryIfPossible(config: SupabaseConfig(), keychain: nil)
                    self.openLibrary(auth: nil, config: SupabaseConfig())
                }
            } else {
                openLibrary(auth: nil, config: SupabaseConfig())
            }
        } else if isolatesCloudLibraries {
            phase = .loading
            isChangingAccount = true
            Task {
                defer { self.isChangingAccount = false }
                let config = SupabaseConfig.load()
                let keychain = self.scopedKeychain(config)
                let auth = HTTPAuthClient(config: config, store: keychain)
                await self.assignLegacyLibraryIfPossible(config: config, keychain: keychain)
                let session = try? await auth.restore()
                self.openProfile(auth: auth, config: config, session: session)
            }
        } else {
            openLibrary(auth: authFactory(), config: SupabaseConfig.load())
        }
    }

    private func openLibrary(auth: (any AuthClient)?, config: SupabaseConfig) {
        phase = .loading
        pendingPlayedCleanup.removeAll()
        removingFeeds.removeAll()
        lastErrorMessage = nil
        playback = nil
        refreshCoordinator?.stop()
        refreshCoordinator = nil
        downloadCoordinator = nil
        cleanupService = nil
        downloadFileStore = nil
        syncScheduler?.stopPeriodic()
        syncScheduler = nil
        syncEngine = nil
        authClient = nil
        do {
            let configuration = try activeConfiguration()
            let opened = try PersistenceStore.open(configuration)
            store = opened
            let repository = opened.makeSubscriptionRepository()
            subscriptionRepository = repository
            let queue = opened.makeQueueRepository()
            let favorites = opened.makeFavoriteRepository()
            let history = opened.makeListeningHistoryRepository()
            let episodeState = opened.makeEpisodeStateRepository()
            let downloads = opened.makeDownloadRepository()
            let syncStore = opened.makeSyncStore()
            queueRepository = queue
            favoriteRepository = favorites
            historyRepository = history
            episodeStateRepository = episodeState

            let files = try activeDownloadFileStore(configuration)
            downloadFileStore = files
            let coordinator = DownloadCoordinator(
                store: downloads,
                files: files,
                transport: downloadTransportFactory()
            )
            downloadCoordinator = coordinator

            let engine = playbackEngineFactory()
            let controller = PlaybackController(
                engine: engine,
                stateRepository: episodeState,
                sleepTimerDefaults: .standard
            )
            controller.attach(
                queue: queue,
                history: history,
                onNowPlayingChange: { [weak self] in
                    guard let self, self.store === opened else { return }
                    self.nowPlaying.publish()
                    self.syncScheduler?.requestSync()
                    self.cleanupReleasedEpisodes(in: opened)
                },
                onEpisodeCompleted: { [weak self] identity in
                    Task { @MainActor in
                        guard self?.store === opened else { return }
                        await self?.handleEpisodeCompleted(identity)
                    }
                },
                onQueueItemRemoved: { [weak self] feedKey, episodeKey in
                    await self?.recordQueueRemovalForSync(feedKey: feedKey, episodeKey: episodeKey)
                },
                localFileURL: { feedKey, episodeKey in
                    await coordinator.localFileURL(feedKey: feedKey, episodeKey: episodeKey)
                },
                nextUnplayed: { [weak self] excluded in
                    guard let self else { return nil }
                    var offset = 0
                    let pageSize = 50
                    while !Task.isCancelled {
                        let episodes = try await repository.unplayedEpisodes(
                            excluding: excluded, limit: pageSize, offset: offset
                        )
                        for episode in episodes {
                            if let identity = await self.playbackIdentity(for: episode, downloads: coordinator) {
                                return identity
                            }
                        }
                        if episodes.count < pageSize { return nil }
                        offset += pageSize
                    }
                    return nil
                }
            )
            playback = controller
            nowPlaying.attach(playback: controller)

            cleanupService = CleanupService(
                downloads: coordinator,
                store: downloads,
                files: files,
                episodeState: { [weak self] in self?.episodeStateRepository },
                currentPlayback: { [weak controller] in
                    guard let controller, controller.status != .ended else { return nil }
                    return controller.current
                },
                subscriptionEpisodes: { [weak self] feedKey in
                    guard let repository = self?.subscriptionRepository else { return [] }
                    return try await repository.listEpisodes(feedKey: feedKey, limit: 500, offset: 0)
                },
                episodeDate: { feedKey, episodeKey in
                    try? await repository.episode(feedKey: feedKey, episodeKey: episodeKey)?.pubDate
                },
                storeURL: configuration.inMemory ? nil : configuration.storeURL
            )

            let refresh = FeedRefreshCoordinator(
                fetcher: fetcherFactory(),
                repository: repository,
                metadataFileURL: configuration.inMemory ? nil
                    : configuration.storeURL.map(FeedRefreshMetadataStore.fileURL(forStore:)),
                observeNetwork: true,
                onLibraryChanged: { [weak self] in
                    self?.libraryRevision &+= 1
                },
                onRefreshSucceeded: { [weak self] subscription, inserted in
                    Task { @MainActor in
                        guard let self, self.store === opened,
                              !self.removingFeeds.contains(subscription.feedKey),
                              let current = try? await repository.fetchSubscription(feedKey: subscription.feedKey),
                              current.status == .active, self.store === opened,
                              !self.removingFeeds.contains(subscription.feedKey) else { return }
                        await coordinator.applyAutoDownload(subscription: current, newlyInserted: inserted)
                        if self.store === opened { self.downloadRevision &+= 1 }
                    }
                }
            )
            refreshCoordinator = refresh

            authClient = auth
            if let auth, cloudAccountsEnabled, !isolatesCloudLibraries || auth.session != nil {
                let remote: any SyncRemote
                if config.isConfigured {
                    remote = HTTPSyncRemote(
                        config: config,
                        accessToken: { auth.session?.accessToken },
                        userID: { auth.session?.userID }
                    )
                } else {
                    remote = MockSyncRemote()
                }
                let local = SyncLocalBridge(
                    syncStore: syncStore,
                    subscriptions: repository,
                    favorites: favorites,
                    history: history,
                    queue: queue,
                    episodeState: episodeState
                )
                let sync = SyncEngine(auth: auth, remote: remote, store: syncStore, local: local)
                syncEngine = sync
                let scheduler = SyncScheduler(engine: sync)
                scheduler.onDone = { [weak self] result in
                    self?.lastSyncResult = result
                    self?.syncRevision &+= 1
                    self?.libraryRevision &+= 1
                    self?.queueRevision &+= 1
                }
                syncScheduler = scheduler
                if isolatesCloudLibraries {
                    scheduler.startPeriodic()
                } else {
                    Task { [weak self] in
                        let restored = try? await auth.restore()
                        guard self?.syncScheduler === scheduler, restored != nil else { return }
                        scheduler.startPeriodic()
                    }
                }
            }

            if isolatesCloudLibraries {
                let owner = UserDefaults.standard.string(forKey: Self.legacyOwnerKey)
                searchHistoryDefaults = libraryProfileID == "previous" || owner == libraryProfileID
                    ? .standard
                    : UserDefaults(suiteName: "studio.mellowbit.larkfm.search." + libraryProfileID) ?? .standard
            }
            phase = .ready
            libraryRevision &+= 1
            controller.restoreLastSessionPaused()
            refresh.start()
            // Reserve the write before scheduling. An immediate reset must wait
            // for reconciliation, including its final reads of the old store.
            guard beginLibraryWrite() else { return }
            Task {
                defer { self.endLibraryWrite() }
                guard self.store === opened else { return }
                await coordinator.reconcileOnLaunch()
                if self.store === opened { self.downloadRevision &+= 1 }
            }
        } catch StoreBootstrapError.injectedFailure {
            clearServices()
            lastErrorMessage = "Storage was forced to fail for recovery testing."
            phase = .unavailable(message: lastErrorMessage ?? "Unavailable")
        } catch StoreBootstrapError.openFailed(let detail) {
            clearServices()
            lastErrorMessage = detail
            // Stable catalog key for UI; keep `detail` in lastErrorMessage for diagnostics.
            phase = .unavailable(message: "Could not open library.")
        } catch {
            clearServices()
            if let localized = error as? LocalizedError,
               let description = localized.errorDescription,
               !description.isEmpty
            {
                lastErrorMessage = description
                phase = .unavailable(message: description)
            } else {
                lastErrorMessage = String(describing: error)
                phase = .unavailable(message: "Could not open library.")
            }
        }
    }

    public func retryOpenStore() {
        bootstrap()
    }

    /// User-initiated recovery: quarantine the on-disk library, then reopen a fresh one.
    public func resetLibraryAndReopen() async {
        guard !isChangingAccount, phase != .loading else { return }
        let openedConfiguration = store?.configuration
        isChangingAccount = true
        await stopCurrentLibrary()
        clearServices()
        isChangingAccount = false
        do {
            // Recovery can also start after an open failure, with no live store.
            let configuration = try openedConfiguration ?? activeConfiguration()
            if let storeURL = configuration.storeURL, !configuration.inMemory {
                try PersistenceStore.quarantineStoreFiles(at: storeURL)
            }
        } catch {
            lastErrorMessage = String(describing: error)
            phase = .unavailable(message: "Could not open library.")
            return
        }
        bootstrap()
    }

    public func persistPlaybackForTermination() async {
        await playback?.persistForTermination()
    }

    public func refreshAll() {
        Task { await refreshCoordinator?.refreshAll() }
    }

    public func refresh(feedKey: FeedKey) {
        guard !removingFeeds.contains(feedKey) else { return }
        _ = refreshCoordinator?.refresh(feedKey: feedKey)
    }

    public func cancelSubscription(feedKey: FeedKey) async throws {
        guard beginLibraryWrite() else { throw PersistenceError.notFound }
        defer { endLibraryWrite() }
        guard let repository = subscriptionRepository, !removingFeeds.contains(feedKey) else {
            throw PersistenceError.notFound
        }
        _ = try await repository.cancelSubscription(feedKey: feedKey)
        await refreshCoordinator?.cancelAndWait(feedKey: feedKey)
        refreshCoordinator?.clearMetadata(for: feedKey)
        if let map = try? await store?.makeSyncStore().fetchPodcastMap(feedKey: feedKey) {
            try? await syncEngine?.recordSubscriptionTombstone(cloudPodcastID: map.cloudPodcastID)
        }
        libraryRevision &+= 1
        syncScheduler?.requestSync()
    }

    public func resubscribe(feedKey: FeedKey) async throws {
        guard beginLibraryWrite() else { return }
        defer { endLibraryWrite() }
        guard !removingFeeds.contains(feedKey), let repository = subscriptionRepository else { return }
        _ = try await repository.resubscribe(feedKey: feedKey)
        libraryRevision &+= 1
        refresh(feedKey: feedKey)
    }

    public func deletePodcast(feedKey: FeedKey) async throws -> DeletePodcastResult {
        guard beginLibraryWrite() else { throw PersistenceError.notFound }
        defer { endLibraryWrite() }
        guard let repository = subscriptionRepository as? SubscriptionStore else {
            return DeletePodcastResult(
                feedKey: feedKey,
                removedEpisodes: 0,
                removedStates: 0,
                removedAliases: 0,
                incompleteMessage: "Store unavailable"
            )
        }
        guard removingFeeds.insert(feedKey).inserted else {
            return DeletePodcastResult(
                feedKey: feedKey, removedEpisodes: 0, removedStates: 0, removedAliases: 0,
                incompleteMessage: "This podcast is already being removed."
            )
        }
        let downloads = downloadCoordinator
        defer {
            downloads?.finishPodcastRemoval(feedKey: feedKey)
            removingFeeds.remove(feedKey)
            libraryRevision &+= 1
            queueRevision &+= 1
            downloadRevision &+= 1
        }
        await refreshCoordinator?.cancelAndWait(feedKey: feedKey)
        if playback?.current?.feedKey == feedKey {
            playback?.stopAndClear(checksCompletion: false)
            await playback?.waitForPendingCommands()
        }
        await downloads?.pauseTransfersForRemoval(feedKey: feedKey)
        let syncUserID = syncEngine == nil ? nil : authClient?.session?.userID
        let deletion = await repository.deletePodcast(feedKey: feedKey, syncUserID: syncUserID)
        guard deletion.result.isComplete else { return deletion.result }

        refreshCoordinator?.clearMetadata(for: feedKey)
        // Launch reconciliation retries managed files left orphaned after the commit.
        for path in deletion.files {
            do {
                try downloadFileStore?.removeRelativePath(path)
            } catch {
                lastErrorMessage = error.localizedDescription
            }
        }
        await downloads?.reloadSnapshots()
        syncScheduler?.requestSync()
        return deletion.result
    }

    public func playNext(_ episode: EpisodeSnapshot) async {
        guard beginLibraryWrite() else { return }
        defer { endLibraryWrite() }
        guard !removingFeeds.contains(episode.feedKey), let queueRepository else { return }
        let entry = QueueEntrySnapshot(
            feedKey: episode.feedKey,
            episodeKey: episode.episodeKey,
            title: episode.title,
            enclosureURL: episode.enclosureURL,
            durationMs: episode.durationMs,
            sortIndex: 0
        )
        _ = try? await queueRepository.playNext(entry)
        queueRevision &+= 1
    }

    public func addToEnd(_ episode: EpisodeSnapshot) async {
        guard beginLibraryWrite() else { return }
        defer { endLibraryWrite() }
        guard !removingFeeds.contains(episode.feedKey), let queueRepository else { return }
        let entry = QueueEntrySnapshot(
            feedKey: episode.feedKey,
            episodeKey: episode.episodeKey,
            title: episode.title,
            enclosureURL: episode.enclosureURL,
            durationMs: episode.durationMs,
            sortIndex: 0
        )
        _ = try? await queueRepository.addToEnd(entry)
        queueRevision &+= 1
    }

    public func removeFromQueue(feedKey: FeedKey, episodeKey: EpisodeKey) async {
        guard beginLibraryWrite() else { return }
        defer { endLibraryWrite() }
        await recordQueueRemovalForSync(feedKey: feedKey, episodeKey: episodeKey)
        try? await queueRepository?.remove(feedKey: feedKey, episodeKey: episodeKey)
    }

    public func toggleFavorite(_ episode: EpisodeSnapshot) async {
        guard beginLibraryWrite() else { return }
        defer { endLibraryWrite() }
        guard !removingFeeds.contains(episode.feedKey), let favoriteRepository else { return }
        let isFav = (try? await favoriteRepository.isFavorite(
            feedKey: episode.feedKey,
            episodeKey: episode.episodeKey
        )) ?? false
        guard !removingFeeds.contains(episode.feedKey) else { return }
        if isFav {
            if let syncStore = store?.makeSyncStore(),
               let map = try? await syncStore.fetchEpisodeMap(
                compositeKey: "\(episode.feedKey.rawValue)|\(episode.episodeKey.rawValue)"
               )
            {
                try? await syncEngine?.recordFavoriteTombstone(cloudEpisodeID: map.cloudEpisodeID)
            }
            try? await favoriteRepository.removeFavorite(
                feedKey: episode.feedKey,
                episodeKey: episode.episodeKey
            )
        } else {
            try? await favoriteRepository.addFavorite(
                FavoriteSnapshot(
                    feedKey: episode.feedKey,
                    episodeKey: episode.episodeKey,
                    title: episode.title,
                    enclosureURL: episode.enclosureURL,
                    durationMs: episode.durationMs
                )
            )
            if DownloadPreferenceSettings.downloadOnFavorite() {
                await download(episode)
            }
        }
        libraryRevision &+= 1
        syncScheduler?.requestSync()
    }

    public func handleEpisodeCompleted(_ identity: EpisodePlaybackIdentity) async {
        libraryRevision &+= 1
        guard DownloadPreferenceSettings.removePlayedDownloads(), let store else { return }
        pendingPlayedCleanup.insert(identity)
        cleanupReleasedEpisodes(in: store)
    }

    private func cleanupReleasedEpisodes(in store: PersistenceStore) {
        guard !pendingPlayedCleanup.isEmpty, let cleanup = cleanupService else { return }
        let protectedID = playback?.status == .ended ? nil : playback?.current?.id
        let released = pendingPlayedCleanup.filter { $0.id != protectedID }
        guard !released.isEmpty else { return }
        pendingPlayedCleanup.subtract(released)
        Task { [weak self] in
            guard DownloadPreferenceSettings.removePlayedDownloads() else { return }
            let states = store.makeEpisodeStateRepository()
            for item in released {
                if (try? await states.fetchState(feedKey: item.feedKey, episodeKey: item.episodeKey))?.isCompleted == true {
                    _ = await cleanup.perform(.episode(feedKey: item.feedKey, episodeKey: item.episodeKey))
                }
            }
            if self?.store === store { self?.downloadRevision &+= 1 }
        }
    }

    public func reconfigureAuth(config: SupabaseConfig) {
        guard cloudAccountsEnabled else { return }
        if isolatesCloudLibraries {
            guard !isChangingAccount else { return }
            isChangingAccount = true
            Task {
                defer { self.isChangingAccount = false }
                await self.stopCurrentLibrary()
                SupabaseConfig.save(config)
                let auth = HTTPAuthClient(config: config, store: self.scopedKeychain(config))
                let session = try? await auth.restore()
                self.openProfile(auth: auth, config: config, session: session)
            }
            return
        }
        SupabaseConfig.save(config)
        let client = HTTPAuthClient(config: config, store: KeychainSessionStore())
        authClient = client
        guard let syncStore = store?.makeSyncStore(),
              let repository = subscriptionRepository,
              let favorites = favoriteRepository,
              let history = historyRepository,
              let queue = queueRepository
        else { return }
        let remote: any SyncRemote = config.isConfigured
            ? HTTPSyncRemote(
                config: config,
                accessToken: { client.session?.accessToken },
                userID: { client.session?.userID }
            )
            : MockSyncRemote()
        let local = SyncLocalBridge(
            syncStore: syncStore,
            subscriptions: repository,
            favorites: favorites,
            history: history,
            queue: queue,
            episodeState: episodeStateRepository
        )
        let sync = SyncEngine(auth: client, remote: remote, store: syncStore, local: local)
        syncEngine = sync
        let scheduler = SyncScheduler(engine: sync)
        scheduler.onDone = { [weak self] result in
            self?.lastSyncResult = result
            self?.syncRevision &+= 1
            self?.libraryRevision &+= 1
            self?.queueRevision &+= 1
        }
        syncScheduler?.stopPeriodic()
        syncScheduler = scheduler
        syncRevision &+= 1
        Task {
            let restored = try? await client.restore()
            if restored != nil {
                await MainActor.run { scheduler.startPeriodic() }
            }
        }
    }

    public func clearListeningHistory() async {
        guard beginLibraryWrite() else { return }
        defer { endLibraryWrite() }
        try? await historyRepository?.clearHistory()
        syncScheduler?.requestSync()
        libraryRevision &+= 1
    }

    public func markEpisode(_ episode: EpisodeSnapshot, completed: Bool) async {
        guard beginLibraryWrite() else { return }
        defer { endLibraryWrite() }
        if playback?.current?.episodeKey == episode.episodeKey,
           playback?.current?.feedKey == episode.feedKey {
            if completed {
                playback?.markCompleted()
            } else {
                playback?.markUnplayed()
                await playback?.waitForPendingCommands()
                libraryRevision &+= 1
            }
            return
        }
        if completed {
            try? await episodeStateRepository?.markCompleted(
                feedKey: episode.feedKey,
                episodeKey: episode.episodeKey
            )
            if DownloadPreferenceSettings.removePlayedDownloads() {
                _ = await cleanupService?.perform(
                    .episode(feedKey: episode.feedKey, episodeKey: episode.episodeKey)
                )
                downloadRevision &+= 1
            }
        } else {
            try? await episodeStateRepository?.markUnplayed(
                feedKey: episode.feedKey,
                episodeKey: episode.episodeKey
            )
        }
        libraryRevision &+= 1
        syncScheduler?.requestSync()
    }

    public func confirmSubscription(
        _ preview: FeedPreview,
        parsed: ParsedFeed? = nil,
        autoDownload: Bool = true,
        explicitlyDownload: Bool = false,
        directoryID: String? = nil
    ) async throws {
        guard beginLibraryWrite() else { throw PersistenceError.notFound }
        defer { endLibraryWrite() }
        guard let store, let downloads = downloadCoordinator else { throw PersistenceError.notFound }
        let repository = store.makeSubscriptionRepository()
        let confirmed = try await repository.confirmSubscribeWithResult(
            feedURL: preview.feedURL, parsed: parsed ?? preview.parsed, aliasURL: preview.originalURL
        )
        let subscription = confirmed.subscription
        let source = parsed ?? preview.parsed
        let episodes = source.episodes.map {
            EpisodeSnapshot(
                feedKey: subscription.feedKey, episodeKey: $0.episodeKey, title: $0.title,
                pubDate: $0.pubDate, durationMs: $0.durationMs, enclosureURL: $0.enclosureURL, summary: $0.summary
            )
        }
        if explicitlyDownload {
            _ = await downloads.enqueueBatch(episodes)
        } else if autoDownload && confirmed.isNew {
            await downloads.applyAutoDownload(subscription: subscription, newlyInserted: episodes)
        }
        let syncStore = store.makeSyncStore()
        if let directoryID, !directoryID.isEmpty {
            try await syncStore.setCatalogID(directoryID, for: subscription.feedKey)
        } else if confirmed.isNew {
            let aliases = Set([preview.feedURL, preview.originalURL].compactMap { $0 })
            Task { [weak self] in
                let country = Locale.current.region?.identifier ?? "US"
                guard let results = try? await ITunesPodcastSearchClient(maxRetries: 0)
                    .search(term: source.title, limit: 10, country: country),
                    let match = results.first(where: { hit in
                        guard let raw = hit.feedURL, let url = try? FeedURLNormalizer.normalize(raw) else { return false }
                        return aliases.contains(url)
                    }), let id = match.collectionId,
                    self?.store === store,
                    (try? await repository.fetchSubscription(feedKey: subscription.feedKey))?.status == .active
                else { return }
                try? await syncStore.setCatalogID(id, for: subscription.feedKey)
                self?.syncScheduler?.requestSync()
            }
        }
        guard self.store === store else { return }
        libraryRevision &+= 1
        downloadRevision &+= 1
        syncScheduler?.requestSync()
    }

    @discardableResult
    public func removeEpisodeDownload(_ episode: EpisodeSnapshot) async -> CleanupReport {
        await cleanUpDownloads(.episode(feedKey: episode.feedKey, episodeKey: episode.episodeKey))
    }

    public func cleanUpDownloads(_ scope: CleanupScope, confirmed plan: CleanupPlan? = nil) async -> CleanupReport {
        guard let cleanupService, beginLibraryWrite() else {
            return CleanupReport(removedFiles: 0, skippedProtected: 0, freedBytes: 0, failures: ["Store unavailable"])
        }
        defer { endLibraryWrite() }
        let report = await cleanupService.perform(scope, confirmed: plan)
        downloadRevision &+= 1
        return report
    }

    public func download(_ episode: EpisodeSnapshot) async {
        guard beginLibraryWrite() else { return }
        defer { endLibraryWrite() }
        guard !removingFeeds.contains(episode.feedKey), let enclosure = episode.enclosureURL else { return }
        _ = await downloadCoordinator?.enqueue(
            feedKey: episode.feedKey,
            episodeKey: episode.episodeKey,
            title: episode.title,
            enclosureURL: enclosure
        )
        downloadRevision &+= 1
    }

    public func downloadEpisodes(_ episodes: [EpisodeSnapshot]) async -> BatchDownloadResult {
        guard beginLibraryWrite() else {
            return BatchDownloadResult(added: 0, alreadyPresent: 0, failed: episodes.count)
        }
        defer { endLibraryWrite() }
        let allowed = episodes.filter { !removingFeeds.contains($0.feedKey) }
        let batch = await downloadCoordinator?.enqueueBatch(allowed)
            ?? BatchDownloadResult(added: 0, alreadyPresent: 0, failed: allowed.count)
        let result = BatchDownloadResult(
            added: batch.added, alreadyPresent: batch.alreadyPresent,
            failed: batch.failed + (episodes.count - allowed.count)
        )
        downloadRevision &+= 1
        return result
    }

    public func latestEpisodes(limit: Int, offset: Int) async throws -> [EpisodeSnapshot] {
        try await store?.makeSubscriptionRepository().latestEpisodes(limit: limit, offset: offset) ?? []
    }

    public func episode(feedKey: FeedKey, episodeKey: EpisodeKey) async throws -> EpisodeSnapshot? {
        try await store?.makeSubscriptionRepository().episode(feedKey: feedKey, episodeKey: episodeKey)
    }

    public func episodes(withIDs ids: Set<String>) async throws -> [EpisodeSnapshot] {
        try await store?.makeSubscriptionRepository().episodes(withIDs: ids) ?? []
    }

    public func historyPage(playedOnly: Bool, limit: Int, offset: Int) async throws -> ListeningHistoryPage {
        try await store?.makeListeningHistoryRepository().historyPage(
            playedOnly: playedOnly, limit: limit, offset: offset
        ) ?? ListeningHistoryPage(items: [], nextOffset: nil)
    }

    public func completedEpisodeIDs(in ids: [String]) async throws -> Set<String> {
        try await store?.makeSubscriptionRepository().completedEpisodeIDs(in: ids) ?? []
    }

    public func playEpisode(_ episode: EpisodeSnapshot) async {
        guard beginLibraryWrite() else { return }
        defer { endLibraryWrite() }
        guard !removingFeeds.contains(episode.feedKey), let playback,
              let identity = await playbackIdentity(for: episode, downloads: downloadCoordinator),
              self.playback === playback else { return }
        playback.play(identity)
    }

    /// A paused stream may have finished downloading while the player was idle.
    public func toggleDownloadedPlayback(_ asset: DownloadAssetSnapshot) async -> Bool {
        if let playback, playback.current?.id == asset.id {
            switch playback.status {
            case .playing, .buffering, .loading:
                playback.pause()
                return true
            case .paused where playback.isPlayingLocalFile:
                playback.resume()
                return true
            default:
                break
            }
        }
        return await playDownloaded(asset)
    }

    public func playDownloaded(_ asset: DownloadAssetSnapshot) async -> Bool {
        guard beginLibraryWrite() else { return false }
        defer { endLibraryWrite() }
        guard !removingFeeds.contains(asset.feedKey), let playback,
              let file = await downloadCoordinator?.localFileURL(feedKey: asset.feedKey, episodeKey: asset.episodeKey),
              self.playback === playback, !removingFeeds.contains(asset.feedKey) else { return false }
        let episode = try? await episode(feedKey: asset.feedKey, episodeKey: asset.episodeKey)
        guard self.playback === playback, !removingFeeds.contains(asset.feedKey) else { return false }
        let remote = URL(string: episode?.enclosureURL ?? asset.enclosureURL).flatMap { url in
            url.host != nil && (url.scheme == "http" || url.scheme == "https") ? url : nil
        }
        playback.play(EpisodePlaybackIdentity(
            feedKey: asset.feedKey, episodeKey: asset.episodeKey, title: episode?.title ?? asset.title,
            enclosureURL: remote ?? file, durationMs: episode?.durationMs, localFileURL: file
        ), requiresLocalFile: true)
        return true
    }

    private func playbackIdentity(
        for episode: EpisodeSnapshot,
        downloads: DownloadCoordinator?
    ) async -> EpisodePlaybackIdentity? {
        let local = await downloads?.localFileURL(feedKey: episode.feedKey, episodeKey: episode.episodeKey)
        let remote = episode.enclosureURL.flatMap(URL.init(string:)).flatMap { url in
            url.scheme == "http" || url.scheme == "https" ? url : nil
        }
        guard let enclosure = remote ?? local else { return nil }
        return EpisodePlaybackIdentity(
            feedKey: episode.feedKey, episodeKey: episode.episodeKey, title: episode.title,
            enclosureURL: enclosure, durationMs: episode.durationMs, localFileURL: local
        )
    }

    public var authConfigured: Bool {
        authClient?.isConfigured ?? false
    }

    public var authSession: AuthSession? {
        authClient?.session
    }

    public func signInEmail(email: String, password: String) async throws {
        try await authenticate { try await $0.signInEmail(email: email, password: password) }
    }

    public func signUpEmail(email: String, password: String) async throws {
        try await authenticate { try await $0.signUpEmail(email: email, password: password) }
    }

    public func signInWithGoogle(open: @MainActor (URL, String) async throws -> URL) async throws {
        try await authenticate { auth in
            guard let client = auth as? HTTPAuthClient,
                  let redirect = URL(string: "studio.mellowbit.larkfm.auth://login/callback") else {
                throw SyncAuthError.notConfigured
            }
            let attempt = try await client.googleAuthorization(redirect: redirect)
            let callback = try await open(attempt.url, redirect.scheme ?? "")
            guard let parts = URLComponents(url: callback, resolvingAgainstBaseURL: false),
                  parts.scheme == redirect.scheme, parts.host == redirect.host, parts.path == redirect.path,
                  parts.fragment == nil,
                  parts.queryItems?.contains(where: { $0.name == "error" }) != true else {
                throw SyncAuthError.invalidCallback
            }
            let codes = parts.queryItems?.filter { $0.name == "code" } ?? []
            guard codes.count == 1, let code = codes.first?.value, !code.isEmpty else {
                throw SyncAuthError.invalidCallback
            }
            return try await client.exchangeGoogleCode(code, verifier: attempt.verifier)
        }
    }

    private func authenticate(_ login: @MainActor (any AuthClient) async throws -> AuthSession) async throws {
        guard cloudAccountsEnabled, !isChangingAccount, let authClient, !isolatesCloudLibraries || authClient.session == nil else {
            throw SyncAuthError.notConfigured
        }
        isChangingAccount = true
        defer { isChangingAccount = false }
        let session = try await login(authClient)
        if isolatesCloudLibraries {
            let config = activeCloudConfig
            let target = profileID(config: config, userID: session.userID)
            if target != libraryProfileID {
                await stopCurrentLibrary()
                openProfile(auth: authClient, config: config, session: session)
            } else {
                syncScheduler?.startPeriodic()
            }
        } else {
            syncScheduler?.startPeriodic()
        }
        syncRevision &+= 1
    }

    public func signOut() async throws {
        guard cloudAccountsEnabled, !isChangingAccount, let authClient else { return }
        isChangingAccount = true
        defer { isChangingAccount = false }
        if isolatesCloudLibraries {
            let config = activeCloudConfig
            await stopCurrentLibrary()
            do {
                try await authClient.signOut()
            } catch {
                openProfile(auth: authClient, config: config, session: authClient.session)
                throw error
            }
            openProfile(auth: authClient, config: config, session: nil)
        } else {
            syncScheduler?.stopPeriodic()
            try await authClient.signOut()
        }
        syncRevision &+= 1
    }

    private var activeCloudConfig = SupabaseConfig()

    private func profileID(config: SupabaseConfig, userID: String) -> String {
        CryptoHashing.sha256Hex(config.projectIdentity + "|" + userID)
    }

    private func scopedKeychain(_ config: SupabaseConfig) -> KeychainSessionStore {
        KeychainSessionStore(account: "supabase-session-" + CryptoHashing.sha256Hex(config.projectIdentity))
    }

    func openProfile(auth: any AuthClient, config: SupabaseConfig, session: AuthSession?) {
        guard cloudAccountsEnabled else { return }
        activeCloudConfig = config
        libraryProfileID = session.map { profileID(config: config, userID: $0.userID) } ?? "local"
        openLibrary(auth: auth, config: config)
    }

    private func activeConfiguration() throws -> PersistenceStoreConfiguration {
        let previous = try configurationFactory()
        guard isolatesCloudLibraries, let url = previous.storeURL, !previous.inMemory,
              libraryProfileID != "previous",
              UserDefaults.standard.string(forKey: Self.legacyOwnerKey) != libraryProfileID else { return previous }
        let directory = url.deletingLastPathComponent()
            .appendingPathComponent("Libraries", isDirectory: true)
            .appendingPathComponent(libraryProfileID, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return PersistenceStoreConfiguration(
            storeURL: directory.appendingPathComponent(url.lastPathComponent),
            forceOpenFailure: previous.forceOpenFailure
        )
    }

    private func activeDownloadFileStore(_ configuration: PersistenceStoreConfiguration) throws -> DownloadFileStore {
        guard isolatesCloudLibraries, let url = configuration.storeURL,
              libraryProfileID != "previous",
              UserDefaults.standard.string(forKey: Self.legacyOwnerKey) != libraryProfileID else {
            return try fileStoreFactory()
        }
        return try DownloadFileStore(
            rootURL: url.deletingLastPathComponent().appendingPathComponent("audio", isDirectory: true)
        )
    }

    private func assignLegacyLibraryIfPossible(config: SupabaseConfig, keychain: KeychainSessionStore?) async {
        let defaults = UserDefaults.standard
        if let owner = defaults.string(forKey: Self.legacyOwnerKey) {
            hasUnassignedLibrary = owner == "unassigned"
            return
        }
        guard let previous = try? configurationFactory(), let url = previous.storeURL,
              FileManager.default.fileExists(atPath: url.path) else { return }

        if defaults.object(forKey: AutoDownloadSettings.enabledKey) == nil {
            AutoDownloadSettings.setEnabled(false)
        }
        if defaults.object(forKey: AutoDownloadSettings.limitKey) == nil {
            AutoDownloadSettings.setLimit(.one)
        }

        var owner = "unassigned"
        if let existing = try? PersistenceStore.open(previous),
           let owners = try? await existing.makeSyncStore().knownAccountIDs() {
            let oldStore = KeychainSessionStore()
            do {
                let stored = try oldStore.load()
                if owners.isEmpty && stored == nil {
                    owner = "local"
                } else if let keychain, let stored, owners == [stored.userID], config.recognizesIssuer(of: stored.accessToken) {
                    if try keychain.load() == nil { try keychain.save(stored) }
                    owner = profileID(config: config, userID: stored.userID)
                }
            } catch {}
        }
        if keychain != nil || owner == "local" {
            defaults.set(owner, forKey: Self.legacyOwnerKey)
        }
        hasUnassignedLibrary = owner == "unassigned"
    }

    public func togglePreviousLibrary() async {
        guard hasUnassignedLibrary, !isChangingAccount,
              let authClient, authClient.session == nil else { return }
        isChangingAccount = true
        defer { isChangingAccount = false }
        await stopCurrentLibrary()
        libraryProfileID = libraryProfileID == "previous" ? "local" : "previous"
        openLibrary(auth: authClient, config: activeCloudConfig)
    }

    func stopCurrentLibrary() async {
        phase = .loading
        syncScheduler?.stopPeriodic()
        await syncEngine?.shutdown()
        await refreshCoordinator?.suspend()
        if activeLibraryWrites > 0 {
            await withCheckedContinuation { libraryWriteWaiter = $0 }
        }
        await playback?.persistForTermination()
        playback?.stopAndClear(checksCompletion: false)
        await playback?.waitForPendingCommands()
        await downloadCoordinator?.suspend()
        lastSyncResult = nil
    }

    private func beginLibraryWrite() -> Bool {
        guard phase == .ready else { return false }
        activeLibraryWrites += 1
        return true
    }

    private func endLibraryWrite() {
        activeLibraryWrites -= 1
        if activeLibraryWrites == 0 {
            libraryWriteWaiter?.resume()
            libraryWriteWaiter = nil
        }
    }

    @discardableResult
    public func syncNow() async -> SyncResult {
        guard cloudAccountsEnabled, !isChangingAccount else { return SyncResult(status: .skipped) }
        if let syncScheduler {
            return await syncScheduler.syncNow()
        }
        if let syncEngine {
            let result = await syncEngine.sync()
            lastSyncResult = result
            syncRevision &+= 1
            return result
        }
        return SyncResult(status: .skipped, error: "sync not ready")
    }

    public func lastSyncTime() async -> Date? {
        await syncEngine?.lastSyncTime()
    }

    public func exportDiagnostics() -> String {
        var report = DiagnosticsExporter.export(
            phase: String(describing: phase),
            libraryRevision: libraryRevision,
            queueRevision: queueRevision,
            downloadRevision: downloadRevision,
            jobCount: downloadCoordinator?.jobs.count ?? 0,
            assetCount: downloadCoordinator?.assets.count ?? 0,
            refreshInterval: RefreshSettings.load().rawValue,
            continuousPlay: PlaybackSettings.continuousPlay(),
            autoDownloadDefault: AutoDownloadSettings.enabled()
        )
        if let result = lastSyncResult {
            report += "\nSync status: \(result.status)\nSync failed steps: \(result.failedSteps.joined(separator: ", "))\n"
        }
        return report
    }

    /// Records a queue tombstone (if mapped) and bumps queue revision / sync debounce.
    /// Used by explicit remove and by playback-driven dequeue/play-from-queue.
    private func recordQueueRemovalForSync(feedKey: FeedKey, episodeKey: EpisodeKey) async {
        if let map = try? await store?.makeSyncStore().fetchEpisodeMap(
            compositeKey: "\(feedKey.rawValue)|\(episodeKey.rawValue)"
        ) {
            try? await syncEngine?.recordQueueTombstone(cloudEpisodeID: map.cloudEpisodeID)
        }
        queueRevision &+= 1
        syncScheduler?.requestSync()
    }

    private func clearServices() {
        store = nil
        subscriptionRepository = nil
        playback = nil
        queueRepository = nil
        favoriteRepository = nil
        historyRepository = nil
        episodeStateRepository = nil
        downloadCoordinator = nil
        cleanupService = nil
        downloadFileStore = nil
        refreshCoordinator?.stop()
        refreshCoordinator = nil
        syncScheduler?.stopPeriodic()
        syncScheduler = nil
        syncEngine = nil
        authClient = nil
    }
}
