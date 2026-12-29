import Foundation
import LarkFMCore
import LarkFMInfrastructure
import Observation

enum LibrarySidebarSelection: Hashable {
    case library
    case continueListening
    case latestEpisodes
    case subscription(String)
    case queue
    case favorites
    case history
    case search
    case downloads
    case settings
}

enum PodcastLibraryAction {
    case unsubscribe(FeedKey)
    case delete(FeedKey)
}

struct ListeningLibraryItem: Identifiable {
    let episode: EpisodeSnapshot
    var progress: EpisodeStateSnapshot? = nil

    var id: String { episode.compositeKey }
}

@MainActor
@Observable
final class LibraryModel {
    static let pageSize = 50

    var activeSubscriptions: [SubscriptionSnapshot] = []
    var cancelledSubscriptions: [SubscriptionSnapshot] = []
    private(set) var recentEpisodes: [FeedKey: [EpisodeSnapshot]] = [:]
    private(set) var isLoadingSubscriptions = true
    private(set) var subscriptionsError: String?
    private(set) var updatingPodcastKeys: Set<FeedKey> = []
    private(set) var queueAndFavoritesError: String?
    var queue: [QueueEntrySnapshot] = []
    private(set) var activity: [ListeningLibraryItem] = []
    private(set) var hasMoreActivity = false
    private(set) var isLoadingActivity = false
    private(set) var activityError: String?
    private var activityOffset = 0
    private var activityGeneration = 0
    var completedIDs: Set<String> = []
    var showsAllHistory = true
    private(set) var historyNextOffset: Int?
    private(set) var isLoadingHistory = false
    private(set) var historyError: String?
    private var historyGeneration = 0
    var favorites: [FavoriteSnapshot] = []
    var history: [ListeningHistorySnapshot] = []
    var selection: LibrarySidebarSelection? = .queue {
        didSet {
            guard selection != oldValue else { return }
            episodeGeneration &+= 1
            episodes = []
            hasMoreEpisodes = false
            isLoadingMoreEpisodes = false
            errorMessage = nil
            activityGeneration &+= 1
            activity = []
            activityOffset = 0
            hasMoreActivity = false
            isLoadingActivity = false
            activityError = nil
            if selection != .history {
                historyGeneration &+= 1
                history = []
                historyNextOffset = nil
                isLoadingHistory = false
            }
            trimCatalog()
        }
    }
    /// Episodes resolved for queue, favorites, and the open podcast, keyed by feed|episode.
    private(set) var episodeCatalog: [String: EpisodeSnapshot] = [:]
    private(set) var episodes: [EpisodeSnapshot] = []
    private(set) var hasMoreEpisodes = false
    private(set) var isLoadingMoreEpisodes = false
    var errorMessage: String?
    var podcastConfirmation: PodcastLibraryAction?
    var podcastActionError: String?
    private var episodeGeneration = 0
    private var episodeOffset = 0
    private var failedEpisodeReset = true
    private var reloadGeneration = 0

    private let services: ApplicationServices

    init(services: ApplicationServices) {
        self.services = services
    }

    var selectedFeedKey: FeedKey? {
        if case .subscription(let raw) = selection {
            return FeedKey(rawValue: raw)
        }
        return nil
    }

    var selectedSubscription: SubscriptionSnapshot? {
        guard let key = selectedFeedKey else { return nil }
        return (activeSubscriptions + cancelledSubscriptions).first { $0.feedKey == key }
    }

    func cachedEpisode(feedKey: FeedKey, episodeKey: EpisodeKey) -> EpisodeSnapshot? {
        episodeCatalog["\(feedKey.rawValue)|\(episodeKey.rawValue)"]
    }

    func reload() async {
        guard let repository = services.subscriptionRepository else { return }
        reloadGeneration &+= 1
        let generation = reloadGeneration
        isLoadingSubscriptions = true
        subscriptionsError = nil
        defer {
            if generation == reloadGeneration { isLoadingSubscriptions = false }
        }
        do {
            let all = try await repository.listSubscriptions(includingCancelled: true)
            let active = all.filter { $0.status == .active }
            let recent = try? await repository.recentEpisodes(for: active.map(\.feedKey), limitPerFeed: 3)
            guard generation == reloadGeneration, !Task.isCancelled else { return }
            activeSubscriptions = active
            recentEpisodes = recent ?? [:]
            cancelledSubscriptions = all.filter { $0.status == .cancelled }
            isLoadingSubscriptions = false
            if let key = selectedFeedKey, !all.contains(where: { $0.feedKey == key }) {
                selection = .library
            }
        } catch {
            if generation == reloadGeneration, !Task.isCancelled {
                subscriptionsError = UserFacingText.error(error)
            }
        }
        do {
            let queue = try await services.queueRepository?.listQueue() ?? []
            let favorites = try await services.favoriteRepository?.listFavorites() ?? []
            let rowIDs = Set(queue.map(\.id) + favorites.map(\.id))
            let snapshots = try await services.episodes(withIDs: rowIDs)
            let completed = try await services.completedEpisodeIDs(in: Array(rowIDs))
            guard generation == reloadGeneration, !Task.isCancelled else { return }
            queueAndFavoritesError = nil
            self.queue = queue
            self.favorites = favorites
            remember(snapshots)
            completedIDs.subtract(rowIDs)
            completedIDs.formUnion(completed)
        } catch {
            guard generation == reloadGeneration, !Task.isCancelled else { return }
            queueAndFavoritesError = UserFacingText.error(error)
        }
        guard generation == reloadGeneration, !Task.isCancelled else { return }
        if let key = selectedFeedKey { await loadEpisodes(for: key, reset: true) }
    }

    func selectSubscription(feedKey: FeedKey) async {
        selection = .subscription(feedKey.rawValue)
        await loadEpisodes(for: feedKey, reset: true)
    }

    func loadMoreEpisodes() async {
        guard let key = selectedFeedKey, hasMoreEpisodes, !isLoadingMoreEpisodes else { return }
        await loadEpisodes(for: key, reset: false)
    }

    func retryEpisodes() async {
        guard let key = selectedFeedKey else { return }
        await loadEpisodes(for: key, reset: failedEpisodeReset)
    }

    func setShowsAllHistory(_ value: Bool) async {
        guard showsAllHistory != value else { return }
        showsAllHistory = value
        history = []
        await loadHistory(reset: true)
    }

    func loadHistory(reset: Bool) async {
        guard reset || !isLoadingHistory, let offset = reset ? 0 : historyNextOffset else { return }
        historyGeneration &+= 1
        let generation = historyGeneration
        let playedOnly = !showsAllHistory
        isLoadingHistory = true
        historyError = nil
        if reset { historyNextOffset = nil }
        defer {
            if generation == historyGeneration { isLoadingHistory = false }
        }
        do {
            let page = try await services.historyPage(playedOnly: playedOnly, limit: Self.pageSize, offset: offset)
            let ids = Set(page.items.map(\.id))
            let snapshots = try await services.episodes(withIDs: ids)
            let completed = playedOnly ? ids : try await services.completedEpisodeIDs(in: Array(ids))
            guard generation == historyGeneration, !Task.isCancelled else { return }
            if reset {
                history = page.items
            } else {
                let known = Set(history.map(\.id))
                history.append(contentsOf: page.items.filter { !known.contains($0.id) })
            }
            historyNextOffset = page.nextOffset
            completedIDs.subtract(ids)
            completedIDs.formUnion(completed)
            remember(snapshots)
        } catch {
            if generation == historyGeneration, !Task.isCancelled {
                historyError = UserFacingText.error(error)
            }
        }
    }

    func loadActivity(for destination: LibrarySidebarSelection, reset: Bool) async {
        guard selection == destination, destination == .continueListening || destination == .latestEpisodes,
              reset || (hasMoreActivity && !isLoadingActivity) else { return }
        activityGeneration &+= 1
        let generation = activityGeneration
        let offset = reset ? 0 : activityOffset
        let limit = reset ? max(Self.pageSize, activityOffset) : Self.pageSize
        isLoadingActivity = true
        activityError = nil
        defer {
            if activityGeneration == generation { isLoadingActivity = false }
        }
        do {
            let page: [ListeningLibraryItem]
            let completed: Set<String>
            if destination == .continueListening {
                let states = try await services.episodeStateRepository?.listResumableStates(limit: limit, offset: offset) ?? []
                let episodes = try await services.episodes(withIDs: Set(states.map(\.id)))
                let byID = Dictionary(uniqueKeysWithValues: episodes.map { ($0.compositeKey, $0) })
                page = states.map { state in
                    let episode = byID[state.id] ?? EpisodeSnapshot(
                        feedKey: state.feedKey, episodeKey: state.episodeKey, title: state.title,
                        durationMs: state.durationMs, enclosureURL: state.enclosureURL
                    )
                    return ListeningLibraryItem(episode: episode, progress: state)
                }
                completed = []
            } else {
                let episodes = try await services.latestEpisodes(limit: limit, offset: offset)
                page = episodes.map { ListeningLibraryItem(episode: $0) }
                completed = try await services.completedEpisodeIDs(in: page.map(\.id))
            }
            guard activityGeneration == generation, selection == destination, !Task.isCancelled else { return }
            if reset {
                activity = page
            } else {
                let known = Set(activity.map(\.id))
                activity.append(contentsOf: page.filter { !known.contains($0.id) })
            }
            activityOffset = offset + page.count
            hasMoreActivity = page.count == limit
            completedIDs.subtract(page.map(\.id))
            completedIDs.formUnion(completed)
            remember(page.map(\.episode))
        } catch {
            if activityGeneration == generation, !Task.isCancelled {
                activityError = UserFacingText.error(error)
            }
        }
    }

    func resubscribe(feedKey key: FeedKey) async {
        guard updatingPodcastKeys.insert(key).inserted else { return }
        defer { updatingPodcastKeys.remove(key) }
        do {
            try await services.resubscribe(feedKey: key)
            await reload()
        } catch {
            podcastActionError = UserFacingText.error(error)
        }
    }

    func performPodcastAction(_ action: PodcastLibraryAction) async {
        podcastConfirmation = nil
        let feedKey: FeedKey
        switch action {
        case .unsubscribe(let key), .delete(let key): feedKey = key
        }
        guard updatingPodcastKeys.insert(feedKey).inserted else { return }
        defer { updatingPodcastKeys.remove(feedKey) }
        do {
            switch action {
            case .unsubscribe(let key):
                try await services.cancelSubscription(feedKey: key)
            case .delete(let key):
                let result = try await services.deletePodcast(feedKey: key)
                if let incomplete = result.incompleteMessage {
                    podcastActionError = UserFacingText.message(incomplete)
                } else if selectedFeedKey == key {
                    selection = .library
                }
            }
            await reload()
        } catch {
            podcastActionError = UserFacingText.error(error)
        }
    }

    func updateAutoDownload(for subscription: SubscriptionSnapshot, enabled: Bool, limit: AutoDownloadLimit) async {
        let key = subscription.feedKey
        guard updatingPodcastKeys.insert(key).inserted else { return }
        defer { updatingPodcastKeys.remove(key) }
        do {
            guard let repository = services.subscriptionRepository else { throw PersistenceError.notFound }
            let updated = try await repository.updateAutoDownload(feedKey: key, enabled: enabled, limit: limit)
            if let index = activeSubscriptions.firstIndex(where: { $0.feedKey == key }) {
                activeSubscriptions[index] = updated
            } else if let index = cancelledSubscriptions.firstIndex(where: { $0.feedKey == key }) {
                cancelledSubscriptions[index] = updated
            }
            services.libraryRevision &+= 1
        } catch {
            podcastActionError = UserFacingText.error(error)
        }
    }

    func publishingCadence(for feedKey: FeedKey) -> String? {
        let dates = (recentEpisodes[feedKey] ?? []).compactMap(\.pubDate).sorted()
        let gaps = zip(dates.dropFirst(), dates).map { newer, older in
            newer.timeIntervalSince(older) / 86_400
        }
        guard gaps.count >= 2 else { return nil }
        if gaps.allSatisfy({ (0.75...1.5).contains($0) }) { return String(localized: "Daily") }
        if gaps.allSatisfy({ (5...9).contains($0) }) { return String(localized: "Weekly") }
        if gaps.allSatisfy({ (11...17).contains($0) }) { return String(localized: "Every Two Weeks") }
        if gaps.allSatisfy({ (25...35).contains($0) }) { return String(localized: "Monthly") }
        return nil
    }

    private func loadEpisodes(for feedKey: FeedKey, reset: Bool) async {
        guard selectedFeedKey == feedKey, let repository = services.subscriptionRepository else { return }
        episodeGeneration &+= 1
        let generation = episodeGeneration
        let offset = reset ? 0 : episodeOffset
        let limit = reset ? max(Self.pageSize, episodes.count) : Self.pageSize
        isLoadingMoreEpisodes = true
        errorMessage = nil
        defer {
            if episodeGeneration == generation { isLoadingMoreEpisodes = false }
        }
        do {
            let page = try await repository.listEpisodes(feedKey: feedKey, limit: limit, offset: offset)
            let ids = page.map(\.compositeKey)
            let completed = try await services.completedEpisodeIDs(in: ids)
            guard episodeGeneration == generation, selectedFeedKey == feedKey, !Task.isCancelled else { return }
            if reset {
                episodes = page
            } else {
                let existing = Set(episodes.map(\.id))
                episodes.append(contentsOf: page.filter { !existing.contains($0.id) })
            }
            remember(page)
            completedIDs.subtract(ids)
            completedIDs.formUnion(completed)
            episodeOffset = offset + page.count
            hasMoreEpisodes = page.count == limit
        } catch {
            if episodeGeneration == generation, selectedFeedKey == feedKey, !Task.isCancelled {
                failedEpisodeReset = reset
                errorMessage = UserFacingText.error(error)
            }
        }
    }

    private func trimCatalog() {
        let keys = Set(queue.map(\.id) + favorites.map(\.id) + history.map(\.id)
            + episodes.map(\.compositeKey) + activity.map(\.id))
        episodeCatalog = episodeCatalog.filter { keys.contains($0.key) }
        completedIDs.formIntersection(keys)
    }

    private func remember(_ list: [EpisodeSnapshot]) {
        trimCatalog()
        for episode in list {
            episodeCatalog[episode.compositeKey] = episode
        }
    }
}
