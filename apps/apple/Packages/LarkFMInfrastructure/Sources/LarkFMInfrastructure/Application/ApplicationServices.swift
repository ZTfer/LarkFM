import Foundation
import LarkFMCore
import Observation

public enum ApplicationServicesPhase: Equatable, Sendable {
    case idle
    case loading
    case ready
    case unavailable(message: String)
}

/// App-scoped service root. Lives across page navigation; owns persistence, playback, refresh.
@MainActor
@Observable
public final class ApplicationServices {
    public private(set) var phase: ApplicationServicesPhase = .idle
    public private(set) var lastErrorMessage: String?

    public private(set) var subscriptionRepository: (any SubscriptionRepository)?
    public private(set) var playback: PlaybackController?
    public private(set) var refreshCoordinator: FeedRefreshCoordinator?

    /// Bumped when the library catalog changes so UI can reload.
    public var libraryRevision: UInt64 = 0

    private var store: PersistenceStore?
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
            let engine = AVPlayerEngine()
            let controller = PlaybackController(
                engine: engine,
                stateRepository: opened.makeEpisodeStateRepository()
            )
            playback = controller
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

    /// Retries opening the store. Never deletes the on-disk library.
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
        let result = try await repository.deletePodcast(feedKey: feedKey)
        libraryRevision &+= 1
        return result
    }

    private func clearServices() {
        store = nil
        subscriptionRepository = nil
        playback = nil
        refreshCoordinator?.stopTimer()
        refreshCoordinator = nil
    }
}
