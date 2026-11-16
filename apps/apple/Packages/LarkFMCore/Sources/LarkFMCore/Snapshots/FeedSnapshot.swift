import Foundation

public struct FeedSnapshot: Hashable, Sendable, Identifiable {
    public var id: FeedKey { feedKey }

    public let feedKey: FeedKey
    public let canonicalURL: URL
    public let title: String
    public let author: String?
    public let summary: String?
    public let artworkURL: String?
    public let updatedAt: Date

    public init(
        feedKey: FeedKey,
        canonicalURL: URL,
        title: String,
        author: String? = nil,
        summary: String? = nil,
        artworkURL: String? = nil,
        updatedAt: Date = Date()
    ) {
        self.feedKey = feedKey
        self.canonicalURL = canonicalURL
        self.title = title
        self.author = author
        self.summary = summary
        self.artworkURL = artworkURL
        self.updatedAt = updatedAt
    }
}

public enum SubscriptionStatus: String, Hashable, Sendable, Codable {
    case active
    case cancelled
}

public struct SubscriptionSnapshot: Hashable, Sendable, Identifiable {
    public var id: FeedKey { feedKey }

    public let feedKey: FeedKey
    public let status: SubscriptionStatus
    public let subscribedAt: Date
    public let lastRefreshedAt: Date?
    public let lastRefreshError: String?
    public let autoDownloadEnabled: Bool
    public let autoDownloadLimit: AutoDownloadLimit
    public let feed: FeedSnapshot?

    public init(
        feedKey: FeedKey,
        status: SubscriptionStatus,
        subscribedAt: Date = Date(),
        lastRefreshedAt: Date? = nil,
        lastRefreshError: String? = nil,
        autoDownloadEnabled: Bool = false,
        autoDownloadLimit: AutoDownloadLimit = .one,
        feed: FeedSnapshot? = nil
    ) {
        self.feedKey = feedKey
        self.status = status
        self.subscribedAt = subscribedAt
        self.lastRefreshedAt = lastRefreshedAt
        self.lastRefreshError = lastRefreshError
        self.autoDownloadEnabled = autoDownloadEnabled
        self.autoDownloadLimit = autoDownloadLimit
        self.feed = feed
    }
}
