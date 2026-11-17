import Foundation
import LarkFMCore
import LarkFMInfrastructure
import Observation

enum LibrarySidebarSelection: Hashable {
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
    var selection: LibrarySidebarSelection?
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

    func reload() async {
        guard let repository = services.subscriptionRepository else {
            activeSubscriptions = []
            cancelledSubscriptions = []
            episodes = []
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

            switch selection {
            case .subscription(let raw):
                let key = FeedKey(rawValue: raw)
                if all.contains(where: { $0.feedKey == key }) {
                    try await loadEpisodes(for: key, reset: true)
                } else {
                    selection = activeSubscriptions.first.map { .subscription($0.feedKey.rawValue) }
                    if let key = selectedFeedKey {
                        try await loadEpisodes(for: key, reset: true)
                    } else {
                        episodes = []
                        hasMoreEpisodes = false
                    }
                }
            case .queue, .favorites, .history, .search, .downloads, .settings:
                episodes = []
                hasMoreEpisodes = false
            case nil:
                selection = activeSubscriptions.first.map { .subscription($0.feedKey.rawValue) }
                if let key = selectedFeedKey {
                    try await loadEpisodes(for: key, reset: true)
                }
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
        hasMoreEpisodes = page.count == Self.pageSize
    }
}
