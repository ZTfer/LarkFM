import Foundation

public struct RefreshApplyResult: Hashable, Sendable {
    public let subscription: SubscriptionSnapshot
    /// Newly inserted episode identities (GUID upgrades are excluded).
    public let newlyInsertedEpisodes: [EpisodeSnapshot]

    public init(subscription: SubscriptionSnapshot, newlyInsertedEpisodes: [EpisodeSnapshot] = []) {
        self.subscription = subscription
        self.newlyInsertedEpisodes = newlyInsertedEpisodes
    }
}
