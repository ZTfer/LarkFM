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

    public var libraryRevision: UInt64 = 0
    public var queueRevision: UInt64 = 0
    public var downloadRevision: UInt64 = 0

    private var store: PersistenceStore?
    private let nowPlaying = NowPlayingBridge()
    private let configurationFactory: @Sendable () throws -> PersistenceStoreConfiguration
    private let fetcherFactory: @Sendable () -> any FeedFetching
    private let downloadTransportFactory: @Sendable () -> any DownloadTransporting
    private let fileStoreFactory: @Sendable () throws -> DownloadFileStore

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
        }
    ) {
        self.configurationFactory = configurationFactory
        self.fetcherFactory = fetcherFactory
        self.downloadTransportFactory = downloadTransportFactory
        self.fileStoreFactory = fileStoreFactory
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
            controller.attach(queue: queue, history: history) { [weak self] in
                self?.nowPlaying.publish()
            }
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
            phase = .unavailable(message: detail)
        } catch {
            clearServices()
            let message = String(describing: error)
            lastErrorMessage = message
            phase = .unavailable(message: message)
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
            phase = .unavailable(message: lastErrorMessage ?? "Unavailable")
            return
        }
        bootstrap()
    }

    public func persistPlaybackForTermination() {
        playback?.persistForTermination()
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
        _ = try await repository.cancelSubscription(feedKey: feedKey)
        libraryRevision &+= 1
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
        try? await queueRepository?.remove(feedKey: feedKey, episodeKey: episodeKey)
        queueRevision &+= 1
    }

    public func toggleFavorite(_ episode: EpisodeSnapshot) async {
        guard let favoriteRepository else { return }
        let isFav = (try? await favoriteRepository.isFavorite(
            feedKey: episode.feedKey,
            episodeKey: episode.episodeKey
        )) ?? false
        if isFav {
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
        }
        libraryRevision &+= 1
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
        } else {
            try? await episodeStateRepository?.markUnplayed(
                feedKey: episode.feedKey,
                episodeKey: episode.episodeKey
            )
        }
        libraryRevision &+= 1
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
    }
}
