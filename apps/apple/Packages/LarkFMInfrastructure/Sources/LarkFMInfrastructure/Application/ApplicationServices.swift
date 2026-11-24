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
    public private(set) var searchService: LocalSearchService?
    public private(set) var downloadFileStore: DownloadFileStore?
    public private(set) var authClient: (any AuthClient)?
    public private(set) var syncEngine: SyncEngine?
    public private(set) var syncScheduler: SyncScheduler?
    public private(set) var lastSyncResult: SyncResult?

    public var libraryRevision: UInt64 = 0
    public var queueRevision: UInt64 = 0
    public var downloadRevision: UInt64 = 0
    public var syncRevision: UInt64 = 0

    /// Visible to package tests for sync-map / download assertions.
    internal private(set) var store: PersistenceStore?
    private let nowPlaying = NowPlayingBridge()
    private let configurationFactory: @Sendable () throws -> PersistenceStoreConfiguration
    private let fetcherFactory: @Sendable () -> any FeedFetching
    private let downloadTransportFactory: @Sendable () -> any DownloadTransporting
    private let fileStoreFactory: @Sendable () throws -> DownloadFileStore
    private let authFactory: @Sendable () -> any AuthClient

    public init(
        configurationFactory: @escaping @Sendable () throws -> PersistenceStoreConfiguration = {
            try PersistenceStoreConfiguration.applicationLibrary()
        },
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
        self.configurationFactory = configurationFactory
        self.fetcherFactory = fetcherFactory
        self.downloadTransportFactory = downloadTransportFactory
        self.fileStoreFactory = fileStoreFactory
        self.authFactory = authFactory
    }

    public func bootstrap() {
        phase = .loading
        lastErrorMessage = nil
        playback = nil
        refreshCoordinator?.stopTimer()
        refreshCoordinator = nil
        downloadCoordinator = nil
        cleanupService = nil
        searchService = nil
        downloadFileStore = nil
        syncScheduler?.stopPeriodic()
        syncScheduler = nil
        syncEngine = nil
        authClient = nil
        do {
            let configuration = try configurationFactory()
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

            let files = try fileStoreFactory()
            downloadFileStore = files
            let coordinator = DownloadCoordinator(
                store: downloads,
                files: files,
                transport: downloadTransportFactory()
            )
            downloadCoordinator = coordinator

            let engine = AVPlayerEngine()
            let controller = PlaybackController(
                engine: engine,
                stateRepository: episodeState
            )
            controller.attach(
                queue: queue,
                history: history,
                onNowPlayingChange: { [weak self] in
                    self?.nowPlaying.publish()
                    self?.syncScheduler?.requestSync()
                },
                onEpisodeCompleted: { [weak self] identity in
                    Task { @MainActor in
                        await self?.handleEpisodeCompleted(identity)
                    }
                },
                onQueueItemRemoved: { [weak self] feedKey, episodeKey in
                    await self?.recordQueueRemovalForSync(feedKey: feedKey, episodeKey: episodeKey)
                },
                localFileURL: { [weak self] feedKey, episodeKey in
                    await self?.downloadCoordinator?.localFileURL(feedKey: feedKey, episodeKey: episodeKey)
                }
            )
            playback = controller
            nowPlaying.attach(playback: controller)

            cleanupService = CleanupService(
                downloads: coordinator,
                store: downloads,
                files: files,
                episodeState: { [weak self] in self?.episodeStateRepository },
                currentPlayback: { [weak self] in self?.playback?.current },
                subscriptionEpisodes: { [weak self] feedKey in
                    guard let repository = self?.subscriptionRepository else { return [] }
                    return try await repository.listEpisodes(feedKey: feedKey, limit: 500, offset: 0)
                }
            )

            searchService = LocalSearchService { [weak self] in
                self?.subscriptionRepository
            }

            let refresh = FeedRefreshCoordinator(
                fetcher: fetcherFactory(),
                repository: repository,
                onLibraryChanged: { [weak self] in
                    self?.libraryRevision &+= 1
                },
                onRefreshSucceeded: { [weak self] subscription, inserted in
                    Task { @MainActor in
                        await self?.downloadCoordinator?.applyAutoDownload(
                            subscription: subscription,
                            newlyInserted: inserted
                        )
                        self?.downloadRevision &+= 1
                    }
                }
            )
            refreshCoordinator = refresh

            let auth = authFactory()
            authClient = auth
            let config = SupabaseConfig.load()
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
            Task {
                // Use restore()'s return value (persisted session only). Do not re-read
                // auth.session afterward — a concurrent sign-in must not race-start periodic.
                let restored = try? await auth.restore()
                await MainActor.run { [weak self] in
                    guard let self, self.syncScheduler === scheduler, restored != nil else { return }
                    scheduler.startPeriodic()
                }
            }

            phase = .ready
            controller.restoreLastSessionPaused()
            refresh.start()
            Task {
                await coordinator.reconcileOnLaunch()
                self.downloadRevision &+= 1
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
    public func resetLibraryAndReopen() {
        do {
            let configuration = try configurationFactory()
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
        _ = refreshCoordinator?.refresh(feedKey: feedKey)
    }

    public func cancelSubscription(feedKey: FeedKey) async throws {
        guard let repository = subscriptionRepository else { return }
        refreshCoordinator?.invalidate(feedKey: feedKey)
        if let map = try? await store?.makeSyncStore().fetchPodcastMap(feedKey: feedKey) {
            try? await syncEngine?.recordSubscriptionTombstone(cloudPodcastID: map.cloudPodcastID)
        }
        _ = try await repository.cancelSubscription(feedKey: feedKey)
        libraryRevision &+= 1
        syncScheduler?.requestSync()
    }

    public func resubscribe(feedKey: FeedKey) async throws {
        guard let repository = subscriptionRepository else { return }
        _ = try await repository.resubscribe(feedKey: feedKey)
        libraryRevision &+= 1
        refresh(feedKey: feedKey)
    }

    public func deletePodcast(feedKey: FeedKey) async throws -> DeletePodcastResult {
        guard let repository = subscriptionRepository else {
            return DeletePodcastResult(
                feedKey: feedKey,
                removedEpisodes: 0,
                removedStates: 0,
                removedAliases: 0,
                incompleteMessage: "Store unavailable"
            )
        }
        refreshCoordinator?.invalidate(feedKey: feedKey)
        if playback?.current?.feedKey == feedKey {
            playback?.stopAndClear()
            await playback?.waitForPendingCommands()
        }
        // Tombstones before local deletes so cloud unsubscribe/queue/favorite removals propagate.
        if let map = try? await store?.makeSyncStore().fetchPodcastMap(feedKey: feedKey) {
            try? await syncEngine?.recordSubscriptionTombstone(cloudPodcastID: map.cloudPodcastID)
        }
        await recordQueueTombstones(forFeedKey: feedKey)
        await recordFavoriteTombstones(forFeedKey: feedKey)
        try? await queueRepository?.removeAll(forFeedKey: feedKey)
        try? await favoriteRepository?.removeAll(forFeedKey: feedKey)
        try? await historyRepository?.removeAll(forFeedKey: feedKey)
        if let cleanup = cleanupService {
            _ = await cleanup.perform(.podcast(feedKey))
        } else {
            try? await store?.makeDownloadRepository().removeAll(forFeedKey: feedKey)
        }
        let result = try await repository.deletePodcast(feedKey: feedKey)
        libraryRevision &+= 1
        queueRevision &+= 1
        downloadRevision &+= 1
        syncScheduler?.requestSync()
        return result
    }

    public func playNext(_ episode: EpisodeSnapshot) async {
        guard let queueRepository else { return }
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
        guard let queueRepository else { return }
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
        await recordQueueRemovalForSync(feedKey: feedKey, episodeKey: episodeKey)
        try? await queueRepository?.remove(feedKey: feedKey, episodeKey: episodeKey)
    }

    public func toggleFavorite(_ episode: EpisodeSnapshot) async {
        guard let favoriteRepository else { return }
        let isFav = (try? await favoriteRepository.isFavorite(
            feedKey: episode.feedKey,
            episodeKey: episode.episodeKey
        )) ?? false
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
        guard DownloadPreferenceSettings.removePlayedDownloads() else { return }
        guard let cleanup = cleanupService else { return }
        _ = await cleanup.perform(
            .episode(feedKey: identity.feedKey, episodeKey: identity.episodeKey)
        )
        downloadRevision &+= 1
    }

    public func reconfigureAuth(config: SupabaseConfig) {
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
        try? await historyRepository?.clearHistory()
        libraryRevision &+= 1
    }

    public func markEpisode(_ episode: EpisodeSnapshot, completed: Bool) async {
        if playback?.current?.episodeKey == episode.episodeKey,
           playback?.current?.feedKey == episode.feedKey {
            if completed {
                playback?.markCompleted()
            } else {
                playback?.markUnplayed()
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

    public func download(_ episode: EpisodeSnapshot) async {
        guard let enclosure = episode.enclosureURL else { return }
        _ = await downloadCoordinator?.enqueue(
            feedKey: episode.feedKey,
            episodeKey: episode.episodeKey,
            title: episode.title,
            enclosureURL: enclosure
        )
        downloadRevision &+= 1
    }

    public func downloadAllVisible(_ episodes: [EpisodeSnapshot]) async -> BatchDownloadResult {
        let result = await downloadCoordinator?.enqueueBatch(episodes)
            ?? BatchDownloadResult(added: 0, alreadyPresent: 0, failed: episodes.count)
        downloadRevision &+= 1
        return result
    }

    public func playEpisode(_ episode: EpisodeSnapshot) async {
        guard let playback else { return }
        let local = await downloadCoordinator?.localFileURL(
            feedKey: episode.feedKey,
            episodeKey: episode.episodeKey
        )
        let remote: URL?
        if let raw = episode.enclosureURL, let url = URL(string: raw),
           url.scheme == "http" || url.scheme == "https" {
            remote = url
        } else {
            remote = nil
        }
        guard let enclosure = remote ?? local else { return }
        playback.play(
            EpisodePlaybackIdentity(
                feedKey: episode.feedKey,
                episodeKey: episode.episodeKey,
                title: episode.title,
                enclosureURL: enclosure,
                durationMs: episode.durationMs,
                localFileURL: local
            )
        )
    }

    public var authConfigured: Bool {
        authClient?.isConfigured ?? false
    }

    public var authSession: AuthSession? {
        authClient?.session
    }

    public func signInEmail(email: String, password: String) async throws {
        guard let authClient else { throw SyncAuthError.notConfigured }
        _ = try await authClient.signInEmail(email: email, password: password)
        syncScheduler?.startPeriodic()
        syncRevision &+= 1
    }

    public func signUpEmail(email: String, password: String) async throws {
        guard let authClient else { throw SyncAuthError.notConfigured }
        _ = try await authClient.signUpEmail(email: email, password: password)
        syncScheduler?.startPeriodic()
        syncRevision &+= 1
    }

    public func signOut() async throws {
        let userID = authClient?.session?.userID
        syncScheduler?.stopPeriodic()
        try await authClient?.signOut()
        if let userID, let syncEngine {
            await syncEngine.clearUserSyncState(userID: userID)
        }
        syncRevision &+= 1
    }

    @discardableResult
    public func syncNow() async -> SyncResult {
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
        DiagnosticsExporter.export(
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

    private func recordQueueTombstones(forFeedKey feedKey: FeedKey) async {
        let items = (try? await queueRepository?.listQueue()) ?? []
        for item in items where item.feedKey == feedKey {
            if let map = try? await store?.makeSyncStore().fetchEpisodeMap(compositeKey: item.compositeKey) {
                try? await syncEngine?.recordQueueTombstone(cloudEpisodeID: map.cloudEpisodeID)
            }
        }
    }

    private func recordFavoriteTombstones(forFeedKey feedKey: FeedKey) async {
        let items = (try? await favoriteRepository?.listFavorites()) ?? []
        for item in items where item.feedKey == feedKey {
            if let map = try? await store?.makeSyncStore().fetchEpisodeMap(compositeKey: item.compositeKey) {
                try? await syncEngine?.recordFavoriteTombstone(cloudEpisodeID: map.cloudEpisodeID)
            }
        }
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
        searchService = nil
        downloadFileStore = nil
        refreshCoordinator?.stopTimer()
        refreshCoordinator = nil
        syncScheduler?.stopPeriodic()
        syncScheduler = nil
        syncEngine = nil
        authClient = nil
    }
}
