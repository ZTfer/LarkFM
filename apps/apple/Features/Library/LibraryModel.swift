import Foundation
import LarkFMCore
import LarkFMInfrastructure
import Observation

@MainActor
@Observable
final class LibraryModel {
    var activeSubscriptions: [SubscriptionSnapshot] = []
    var cancelledSubscriptions: [SubscriptionSnapshot] = []
    var selectedFeedKey: FeedKey?
    var episodes: [EpisodeSnapshot] = []
    var errorMessage: String?
    var deleteConfirmFeedKey: FeedKey?
    var lastDeleteIncomplete: String?

    private let services: ApplicationServices

    init(services: ApplicationServices) {
        self.services = services
    }

    var selectedSubscription: SubscriptionSnapshot? {
        let all = activeSubscriptions + cancelledSubscriptions
        return all.first { $0.feedKey == selectedFeedKey }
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
            if let selected = selectedFeedKey,
               all.contains(where: { $0.feedKey == selected }) {
                try await loadEpisodes(for: selected)
            } else {
                selectedFeedKey = activeSubscriptions.first?.feedKey
                    ?? cancelledSubscriptions.first?.feedKey
                if let key = selectedFeedKey {
                    try await loadEpisodes(for: key)
                } else {
                    episodes = []
                }
            }
            errorMessage = nil
        } catch {
            errorMessage = String(describing: error)
        }
    }

    func select(feedKey: FeedKey) async {
        selectedFeedKey = feedKey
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
                lastDeleteIncomplete = incomplete
                errorMessage = incomplete
            } else {
                lastDeleteIncomplete = nil
                selectedFeedKey = nil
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
