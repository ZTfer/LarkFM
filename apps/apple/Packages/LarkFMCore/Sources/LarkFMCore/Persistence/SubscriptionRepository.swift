import Foundation

/// Controlled write/read boundary for subscriptions and feed catalog.
public protocol SubscriptionRepository: FeedRefreshRepository {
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

    /// Upsert catalog feed from cloud podcast row without forcing an active subscription.
    func upsertCatalogFeed(
        feedURL: URL,
        title: String,
        author: String?,
        summary: String?,
        artworkURL: String?,
        contentUpdatedAt: Date
    ) async throws -> FeedKey

    /// Upsert a single catalog episode from cloud (LWW via contentUpdatedAt).
    @discardableResult
    func upsertCatalogEpisode(
        feedKey: FeedKey,
        title: String,
        guid: String?,
        link: String?,
        enclosureURL: String?,
        pubDate: Date?,
        durationMs: Int?,
        summary: String?,
        contentUpdatedAt: Date
    ) async throws -> EpisodeSnapshot?

    func cancelSubscription(feedKey: FeedKey) async throws -> SubscriptionSnapshot
    func resubscribe(feedKey: FeedKey) async throws -> SubscriptionSnapshot
    func activateCloudSubscription(feedKey: FeedKey, subscribedAt: Date) async throws
    func deletePodcast(feedKey: FeedKey) async throws -> DeletePodcastResult

    func updateAutoDownload(
        feedKey: FeedKey,
        enabled: Bool,
        limit: AutoDownloadLimit
    ) async throws -> SubscriptionSnapshot
    func listEpisodes(feedKey: FeedKey, limit: Int, offset: Int) async throws -> [EpisodeSnapshot]
    func recentEpisodes(for feedKeys: [FeedKey], limitPerFeed: Int) async throws -> [FeedKey: [EpisodeSnapshot]]
    func episode(feedKey: FeedKey, episodeKey: EpisodeKey) async throws -> EpisodeSnapshot?
    /// Search podcast titles and episode titles (local only).
    func searchTitles(query: String, limit: Int) async throws -> [SearchHit]
    func searchPage(query: String, kind: SearchHit.Kind, limit: Int, offset: Int) async throws -> SearchPage

    /// Resolve stable feed key for a URL, honoring FeedAlias.
    func resolveFeedKey(for url: URL) async throws -> FeedKey
}

public protocol FeedRefreshRepository: Sendable {
    func fetchSubscription(feedKey: FeedKey) async throws -> SubscriptionSnapshot?
    func listSubscriptions(includingCancelled: Bool) async throws -> [SubscriptionSnapshot]

    /// Merge a complete refresh into the matching active subscription.
    func applyRefresh(
        feedKey: FeedKey,
        parsed: ParsedFeed,
        finalURL: URL?,
        matching expected: SubscriptionSnapshot?
    ) async throws -> RefreshApplyResult

    /// Record a successful check without writing feed or episode content.
    func markRefreshNotModified(matching expected: SubscriptionSnapshot) async throws -> SubscriptionSnapshot
    func markRefreshFailure(matching expected: SubscriptionSnapshot, message: String) async throws
}

public extension FeedRefreshRepository {
    func applyRefresh(feedKey: FeedKey, parsed: ParsedFeed, finalURL: URL?) async throws -> RefreshApplyResult {
        try await applyRefresh(feedKey: feedKey, parsed: parsed, finalURL: finalURL, matching: nil)
    }
}

public extension SubscriptionRepository {
    func recentEpisodes(for feedKeys: [FeedKey], limitPerFeed: Int) async throws -> [FeedKey: [EpisodeSnapshot]] {
        var result: [FeedKey: [EpisodeSnapshot]] = [:]
        for key in feedKeys {
            result[key] = try await listEpisodes(feedKey: key, limit: limitPerFeed, offset: 0)
        }
        return result
    }

    func episode(feedKey: FeedKey, episodeKey: EpisodeKey) async throws -> EpisodeSnapshot? {
        let episodes = try await listEpisodes(feedKey: feedKey, limit: 0, offset: 0)
        return episodes.first { $0.episodeKey == episodeKey }
    }

    func activateCloudSubscription(feedKey: FeedKey, subscribedAt: Date) async throws {
        if try await fetchSubscription(feedKey: feedKey) != nil {
            _ = try await resubscribe(feedKey: feedKey)
        }
    }

    func listSubscriptions() async throws -> [SubscriptionSnapshot] {
        try await listSubscriptions(includingCancelled: false)
    }
}

public struct EpisodeSnapshot: Hashable, Sendable, Identifiable {
    public var id: String { episodeKey.rawValue }
    public var compositeKey: String { "\(feedKey.rawValue)|\(episodeKey.rawValue)" }

    public let feedKey: FeedKey
    public let episodeKey: EpisodeKey
    public let title: String
    public let pubDate: Date?
    public let durationMs: Int?
    public let enclosureURL: String?
    public let summary: String?
    public let guid: String?
    public let link: String?
    public let contentUpdatedAt: Date?
    public let artworkURL: String?

    public var cloudGUID: String? {
        [guid, link, enclosureURL].compactMap { value in
            value?.trimmingCharacters(in: .whitespacesAndNewlines)
        }.first { !$0.isEmpty }
    }

    public init(
        feedKey: FeedKey,
        episodeKey: EpisodeKey,
        title: String,
        pubDate: Date? = nil,
        durationMs: Int? = nil,
        enclosureURL: String? = nil,
        summary: String? = nil,
        guid: String? = nil,
        link: String? = nil,
        contentUpdatedAt: Date? = nil,
        artworkURL: String? = nil
    ) {
        self.feedKey = feedKey
        self.episodeKey = episodeKey
        self.title = title
        self.pubDate = pubDate
        self.durationMs = durationMs
        self.enclosureURL = enclosureURL
        self.summary = summary
        self.guid = guid
        self.link = link
        self.contentUpdatedAt = contentUpdatedAt
        self.artworkURL = artworkURL
    }
}
