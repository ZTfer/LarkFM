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

    /// Upsert feed metadata and episodes without changing subscription status.
    func applyRefresh(
        feedKey: FeedKey,
        parsed: ParsedFeed,
        finalURL: URL?
    ) async throws -> RefreshApplyResult

    func markRefreshFailure(feedKey: FeedKey, message: String) async throws

    func cancelSubscription(feedKey: FeedKey) async throws -> SubscriptionSnapshot
    func resubscribe(feedKey: FeedKey) async throws -> SubscriptionSnapshot
    func deletePodcast(feedKey: FeedKey) async throws -> DeletePodcastResult

    func fetchSubscription(feedKey: FeedKey) async throws -> SubscriptionSnapshot?
    func updateAutoDownload(
        feedKey: FeedKey,
        enabled: Bool,
        limit: AutoDownloadLimit
    ) async throws -> SubscriptionSnapshot
    func listSubscriptions(includingCancelled: Bool) async throws -> [SubscriptionSnapshot]
    func listEpisodes(feedKey: FeedKey, limit: Int, offset: Int) async throws -> [EpisodeSnapshot]
    /// Search podcast titles and episode titles (local only).
    func searchTitles(query: String, limit: Int) async throws -> [SearchHit]

    /// Resolve stable feed key for a URL, honoring FeedAlias.
    func resolveFeedKey(for url: URL) async throws -> FeedKey
}

public extension SubscriptionRepository {
    func listSubscriptions() async throws -> [SubscriptionSnapshot] {
        try await listSubscriptions(includingCancelled: false)
    }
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
