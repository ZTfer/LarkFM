import Foundation
import LarkFMCore

public struct FeedPreview: Sendable {
    public let feedURL: URL
    public let feedKey: FeedKey
    public let parsed: ParsedFeed
    public let alreadySubscribed: Bool

    public init(feedURL: URL, feedKey: FeedKey, parsed: ParsedFeed, alreadySubscribed: Bool) {
        self.feedURL = feedURL
        self.feedKey = feedKey
        self.parsed = parsed
        self.alreadySubscribed = alreadySubscribed
    }
}

public struct FeedPreviewService: Sendable {
    private let fetcher: any FeedFetching
    private let repository: any SubscriptionRepository

    public init(fetcher: any FeedFetching, repository: any SubscriptionRepository) {
        self.fetcher = fetcher
        self.repository = repository
    }

    /// Loads and parses a feed without writing a subscription.
    public func preview(rawURL: String) async throws -> FeedPreview {
        let normalized = try FeedURLNormalizer.normalize(rawURL)
        let feedKey = try await repository.resolveFeedKey(for: normalized)
        let (data, finalURL) = try await fetcher.fetchData(from: normalized)
        let parsed = try RSSFeedParser.parse(data: data)
        // Prefer alias resolution on the final URL as well (redirected hosts).
        let resolvedKey = try await repository.resolveFeedKey(for: finalURL)
        let stableKey = resolvedKey
        let existing = try await repository.fetchSubscription(feedKey: stableKey)
        let already = existing?.status == .active
        return FeedPreview(
            feedURL: normalized,
            feedKey: stableKey == feedKey ? feedKey : stableKey,
            parsed: parsed,
            alreadySubscribed: already
        )
    }
}
