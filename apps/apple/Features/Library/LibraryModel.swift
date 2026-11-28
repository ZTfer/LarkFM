import Foundation
import LarkFMCore
import LarkFMInfrastructure
import Observation

enum LibrarySidebarSelection: Hashable {
    case library
    case subscription(String)
    case queue
    case favorites
    case history
    case search
    case downloads
    case settings
}

@MainActor
@Observable
final class LibraryModel {
    static let pageSize = 50

    var activeSubscriptions: [SubscriptionSnapshot] = []
    var cancelledSubscriptions: [SubscriptionSnapshot] = []
    var queue: [QueueEntrySnapshot] = []
    var unplayed: [EpisodeSnapshot] = []
    var hasMoreUnplayed = false
    private(set) var isLoadingUnplayed = false
    private var unplayedGeneration = 0
    var completedIDs: Set<String> = []
    var showsAllHistory = false
    private(set) var historyNextOffset: Int?
    private(set) var isLoadingHistory = false
    private(set) var historyError: String?
    private var historyGeneration = 0
    var favorites: [FavoriteSnapshot] = []
    var history: [ListeningHistorySnapshot] = []
    var selection: LibrarySidebarSelection? = .queue
    /// Episodes resolved for queue, favorites, and the open podcast, keyed by feed|episode.
    private(set) var episodeCatalog: [String: EpisodeSnapshot] = [:]
    var episodes: [EpisodeSnapshot] = []
    var hasMoreEpisodes = false
    var isLoadingMoreEpisodes = false
    var errorMessage: String?
    var deleteConfirmFeedKey: FeedKey?
    var deleteError: String?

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
        guard let repository = services.subscriptionRepository else {
            activeSubscriptions = []
            cancelledSubscriptions = []
            unplayed = []
            history = []
            historyNextOffset = nil
            completedIDs = []
            episodes = []
            episodeCatalog = [:]
            hasMoreEpisodes = false
            return
        }
        do {
            let all = try await repository.listSubscriptions(includingCancelled: true)
            activeSubscriptions = all.filter { $0.status == .active }
            cancelledSubscriptions = all.filter { $0.status == .cancelled }
            queue = (try? await services.queueRepository?.listQueue()) ?? []
            favorites = (try? await services.favoriteRepository?.listFavorites()) ?? []
            let rowIDs = Set(queue.map(\.id) + favorites.map(\.id))
            let snapshots = try await services.episodes(withIDs: rowIDs)
            let completed = try await services.completedEpisodeIDs(in: Array(rowIDs))
            guard !Task.isCancelled else { return }
            episodeCatalog = [:]
            remember(snapshots)
            completedIDs = completed
            await loadHistory(reset: true)
            guard !Task.isCancelled else { return }
            await loadUnplayed(reset: true)
            guard !Task.isCancelled else { return }

            switch selection {
            case .subscription(let raw):
                let key = FeedKey(rawValue: raw)
                if all.contains(where: { $0.feedKey == key }) {
                    try await loadEpisodes(for: key, reset: true)
                } else {
                    selection = .library
                    episodes = []
                    hasMoreEpisodes = false
                }
            case .library, .queue, .favorites, .history, .search, .downloads, .settings:
                episodes = []
                hasMoreEpisodes = false
            case nil:
                selection = .queue
                episodes = []
                hasMoreEpisodes = false
            }
            errorMessage = nil
        } catch {
            errorMessage = UserFacingText.error(error)
        }
    }

    func selectSubscription(feedKey: FeedKey) async {
        selection = .subscription(feedKey.rawValue)
        do {
            try await loadEpisodes(for: feedKey, reset: true)
        } catch {
            errorMessage = UserFacingText.error(error)
        }
    }

    func loadMoreEpisodes() async {
        guard let key = selectedFeedKey, hasMoreEpisodes, !isLoadingMoreEpisodes else { return }
        do {
            try await loadEpisodes(for: key, reset: false)
        } catch {
            errorMessage = UserFacingText.error(error)
        }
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
            guard generation == historyGeneration, playedOnly != showsAllHistory, !Task.isCancelled else { return }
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

    func loadUnplayed(reset: Bool) async {
        guard reset || !isLoadingUnplayed else { return }
        unplayedGeneration += 1
        let generation = unplayedGeneration
        isLoadingUnplayed = true
        defer {
            if unplayedGeneration == generation { isLoadingUnplayed = false }
        }
        let offset = reset ? 0 : unplayed.count
        do {
            let page = try await services.unplayedEpisodes(
                excluding: Set(queue.map(\.id)), limit: Self.pageSize, offset: offset
            )
            guard unplayedGeneration == generation, !Task.isCancelled else { return }
            if reset {
                unplayed = page
            } else {
                let existing = Set(unplayed.map(\.compositeKey))
                unplayed.append(contentsOf: page.filter { !existing.contains($0.compositeKey) })
            }
            hasMoreUnplayed = page.count == Self.pageSize
        } catch {
            if unplayedGeneration == generation {
                errorMessage = UserFacingText.error(error)
            }
        }
    }

    func resubscribeSelected() async {
        guard let key = selectedFeedKey else { return }
        do {
            try await services.resubscribe(feedKey: key)
            await reload()
        } catch {
            errorMessage = UserFacingText.error(error)
        }
    }

    func confirmDeleteSelected() {
        deleteConfirmFeedKey = selectedFeedKey
    }

    func performDelete(feedKey key: FeedKey) async {
        deleteConfirmFeedKey = nil
        do {
            let result = try await services.deletePodcast(feedKey: key)
            if let incomplete = result.incompleteMessage {
                deleteError = UserFacingText.message(incomplete)
            } else if selectedFeedKey == key {
                selection = .library
            }
            await reload()
        } catch {
            deleteError = UserFacingText.error(error)
        }
    }

    private func loadEpisodes(for feedKey: FeedKey, reset: Bool) async throws {
        guard let repository = services.subscriptionRepository else {
            episodes = []
            hasMoreEpisodes = false
            return
        }
        if reset {
            episodes = []
            hasMoreEpisodes = false
        }
        isLoadingMoreEpisodes = true
        defer { isLoadingMoreEpisodes = false }
        let offset = reset ? 0 : episodes.count
        let page = try await repository.listEpisodes(
            feedKey: feedKey,
            limit: Self.pageSize,
            offset: offset
        )
        if reset {
            episodes = page
        } else {
            let existing = Set(episodes.map(\.id))
            let appended = page.filter { !existing.contains($0.id) }
            episodes.append(contentsOf: appended)
        }
        remember(page)
        completedIDs.formUnion((try? await services.completedEpisodeIDs(
            in: page.map(\.compositeKey)
        )) ?? [])
        hasMoreEpisodes = page.count == Self.pageSize
    }

    private func remember(_ list: [EpisodeSnapshot]) {
        for episode in list {
            episodeCatalog[episode.compositeKey] = episode
        }
    }
}
