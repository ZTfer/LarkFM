import Foundation

public struct RefreshApplyResult: Hashable, Sendable {
    public let subscription: SubscriptionSnapshot
    /// Newly inserted episode identities (GUID upgrades are excluded).
    public let newlyInsertedEpisodes: [EpisodeSnapshot]

    /// A future refresh still needs the feed body to retry a deferred GUID upgrade.
    public let hasDeferredIdentityUpgrades: Bool

    public init(
        subscription: SubscriptionSnapshot,
        newlyInsertedEpisodes: [EpisodeSnapshot] = [],
        hasDeferredIdentityUpgrades: Bool = false
    ) {
        self.subscription = subscription
        self.newlyInsertedEpisodes = newlyInsertedEpisodes
        self.hasDeferredIdentityUpgrades = hasDeferredIdentityUpgrades
    }
}
