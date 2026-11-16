import Foundation
import LarkFMCore
import LarkFMInfrastructure
import Observation

@MainActor
@Observable
final class LibraryModel {
    var subscriptions: [SubscriptionSnapshot] = []
    var selectedFeedKey: FeedKey?
    var episodes: [EpisodeSnapshot] = []
    var errorMessage: String?

    private let services: ApplicationServices

    init(services: ApplicationServices) {
        self.services = services
    }

    func reload() async {
        guard let repository = services.subscriptionRepository else {
            subscriptions = []
            episodes = []
            return
        }
        do {
            subscriptions = try await repository.listSubscriptions()
                .filter { $0.status == .active }
            if let selected = selectedFeedKey,
               subscriptions.contains(where: { $0.feedKey == selected }) {
                try await loadEpisodes(for: selected)
            } else {
                selectedFeedKey = subscriptions.first?.feedKey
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

    private func loadEpisodes(for feedKey: FeedKey) async throws {
        guard let repository = services.subscriptionRepository else {
            episodes = []
            return
        }
        episodes = try await repository.listEpisodes(feedKey: feedKey, limit: 50, offset: 0)
    }
}
