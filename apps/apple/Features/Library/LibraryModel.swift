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
            history = (try? await services.historyRepository?.listHistory(limit: 100)) ?? []
            episodeCatalog = [:]
            let catalogKeys = Set(
                queue.map(\.feedKey) + favorites.map(\.feedKey) + history.map(\.feedKey)
            )
            for key in catalogKeys {
                if let page = try? await repository.listEpisodes(feedKey: key, limit: 200, offset: 0) {
                    remember(page)
                }
            }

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

    func cancelSelected() async {
        guard let key = selectedFeedKey else { return }
        do {
            try await services.cancelSubscription(feedKey: key)
            await reload()
        } catch {
            errorMessage = UserFacingText.error(error)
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

    func performDelete() async {
        guard let key = deleteConfirmFeedKey else { return }
        deleteConfirmFeedKey = nil
        do {
            let result = try await services.deletePodcast(feedKey: key)
            if let incomplete = result.incompleteMessage {
                errorMessage = UserFacingText.message(incomplete)
            } else {
                selection = nil
            }
            await reload()
        } catch {
            errorMessage = UserFacingText.error(error)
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
        hasMoreEpisodes = page.count == Self.pageSize
    }

    private func remember(_ list: [EpisodeSnapshot]) {
        for episode in list {
            episodeCatalog["\(episode.feedKey.rawValue)|\(episode.episodeKey.rawValue)"] = episode
        }
    }
}
