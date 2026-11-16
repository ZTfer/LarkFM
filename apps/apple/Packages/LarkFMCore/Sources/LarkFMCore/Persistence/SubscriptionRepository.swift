import Foundation

/// Controlled write/read boundary for subscriptions and feed catalog.
public protocol SubscriptionRepository: Sendable {
    func upsertFeedAndSubscribe(
        url: URL,
        title: String,
        author: String?
    ) async throws -> SubscriptionSnapshot

    /// Persist a parsed feed preview as an active subscription (idempotent).
    func confirmSubscribe(
        feedURL: URL,
        parsed: ParsedFeed
    ) async throws -> SubscriptionSnapshot

    func fetchSubscription(feedKey: FeedKey) async throws -> SubscriptionSnapshot?
    func listSubscriptions() async throws -> [SubscriptionSnapshot]
    func listEpisodes(feedKey: FeedKey, limit: Int, offset: Int) async throws -> [EpisodeSnapshot]
}

public struct EpisodeSnapshot: Hashable, Sendable, Identifiable {
    public var id: String { episodeKey.rawValue }

    public let feedKey: FeedKey
    public let episodeKey: EpisodeKey
    public let title: String
    public let pubDate: Date?
    public let durationMs: Int?
    public let enclosureURL: String?
    public let summary: String?

    public init(
        feedKey: FeedKey,
        episodeKey: EpisodeKey,
        title: String,
        pubDate: Date? = nil,
        durationMs: Int? = nil,
        enclosureURL: String? = nil,
        summary: String? = nil
    ) {
        self.feedKey = feedKey
        self.episodeKey = episodeKey
        self.title = title
        self.pubDate = pubDate
        self.durationMs = durationMs
        self.enclosureURL = enclosureURL
        self.summary = summary
    }
}
