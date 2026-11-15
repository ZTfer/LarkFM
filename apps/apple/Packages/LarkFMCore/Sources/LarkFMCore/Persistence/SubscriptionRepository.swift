import Foundation

/// Controlled write/read boundary for subscription samples. Implementations live in Infrastructure.
public protocol SubscriptionRepository: Sendable {
    func upsertFeedAndSubscribe(
        url: URL,
        title: String,
        author: String?
    ) async throws -> SubscriptionSnapshot

    func fetchSubscription(feedKey: FeedKey) async throws -> SubscriptionSnapshot?
    func listSubscriptions() async throws -> [SubscriptionSnapshot]
}
