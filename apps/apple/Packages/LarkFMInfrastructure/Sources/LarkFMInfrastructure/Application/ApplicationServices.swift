import Foundation
import LarkFMCore
import Observation

public enum ApplicationServicesPhase: Equatable, Sendable {
    case idle
    case loading
    case ready
    case unavailable(message: String)
}

/// App-scoped service root: persistence, playback, refresh, queue, library UX.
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

    public var libraryRevision: UInt64 = 0
    public var queueRevision: UInt64 = 0

    private var store: PersistenceStore?
    private let nowPlaying = NowPlayingBridge()
    private let configurationFactory: @Sendable () throws -> PersistenceStoreConfiguration
    private let fetcherFactory: @Sendable () -> any FeedFetching

    public init(
        configurationFactory: @escaping @Sendable () throws -> PersistenceStoreConfiguration = {
            PersistenceStoreConfiguration()
        },
        fetcherFactory: @escaping @Sendable () -> any FeedFetching = {
            URLSessionFeedFetcher()
        }
    ) {
        self.configurationFactory = configurationFactory
        self.fetcherFactory = fetcherFactory
    }

    public func bootstrap() {
        phase = .loading
        lastErrorMessage = nil
        playback = nil
        refreshCoordinator?.stopTimer()
        refreshCoordinator = nil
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
            queueRepository = queue
            favoriteRepository = favorites
            historyRepository = history
            episodeStateRepository = episodeState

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

            let coordinator = FeedRefreshCoordinator(
                fetcher: fetcherFactory(),
                repository: repository,
                onLibraryChanged: { [weak self] in
                    self?.libraryRevision &+= 1
                }
            )
            refreshCoordinator = coordinator
            phase = .ready
            controller.restoreLastSessionPaused()
            coordinator.start()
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
        let result = try await repository.deletePodcast(feedKey: feedKey)
        libraryRevision &+= 1
        queueRevision &+= 1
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

    private func clearServices() {
        store = nil
        subscriptionRepository = nil
        playback = nil
        queueRepository = nil
        favoriteRepository = nil
        historyRepository = nil
        episodeStateRepository = nil
        refreshCoordinator?.stopTimer()
        refreshCoordinator = nil
    }
}
