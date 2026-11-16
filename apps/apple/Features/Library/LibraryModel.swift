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
    var activeSubscriptions: [SubscriptionSnapshot] = []
    var cancelledSubscriptions: [SubscriptionSnapshot] = []
    var queue: [QueueEntrySnapshot] = []
    var favorites: [FavoriteSnapshot] = []
    var history: [ListeningHistorySnapshot] = []
    var selection: LibrarySidebarSelection?
    var episodes: [EpisodeSnapshot] = []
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
                    try await loadEpisodes(for: key)
                } else {
                    selection = activeSubscriptions.first.map { .subscription($0.feedKey.rawValue) }
                    if let key = selectedFeedKey {
                        try await loadEpisodes(for: key)
                    } else {
                        episodes = []
                    }
                }
            case .queue, .favorites, .history, .search, .downloads, .settings:
                episodes = []
            case nil:
                selection = activeSubscriptions.first.map { .subscription($0.feedKey.rawValue) }
                if let key = selectedFeedKey {
                    try await loadEpisodes(for: key)
                }
            }
            errorMessage = nil
        } catch {
            errorMessage = String(describing: error)
        }
    }

    func selectSubscription(feedKey: FeedKey) async {
        selection = .subscription(feedKey.rawValue)
        do {
            try await loadEpisodes(for: feedKey)
        } catch {
            errorMessage = String(describing: error)
        }
    }

    func cancelSelected() async {
        guard let key = selectedFeedKey else { return }
        do {
            try await services.cancelSubscription(feedKey: key)
            await reload()
        } catch {
            errorMessage = String(describing: error)
        }
    }

    func resubscribeSelected() async {
        guard let key = selectedFeedKey else { return }
        do {
            try await services.resubscribe(feedKey: key)
            await reload()
        } catch {
            errorMessage = String(describing: error)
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
                errorMessage = incomplete
            } else {
                selection = nil
            }
            await reload()
        } catch {
            errorMessage = String(describing: error)
        }
    }

    private func loadEpisodes(for feedKey: FeedKey) async throws {
        guard let repository = services.subscriptionRepository else {
            episodes = []
            return
        }
        episodes = try await repository.listEpisodes(feedKey: feedKey, limit: 50, offset: 0)
    }
}
