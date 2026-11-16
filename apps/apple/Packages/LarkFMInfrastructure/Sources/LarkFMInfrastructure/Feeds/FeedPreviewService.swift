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
        let feedKey = FeedKey.fromNormalizedURL(normalized)
        let (data, _) = try await fetcher.fetchData(from: normalized)
        let parsed = try RSSFeedParser.parse(data: data)
        let existing = try await repository.fetchSubscription(feedKey: feedKey)
        let already = existing?.status == .active
        return FeedPreview(
            feedURL: normalized,
            feedKey: feedKey,
            parsed: parsed,
            alreadySubscribed: already
        )
    }
}
