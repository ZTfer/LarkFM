import Foundation

public struct FavoriteSnapshot: Hashable, Sendable, Identifiable {
    public var id: String { compositeKey }
    public var compositeKey: String { "\(feedKey.rawValue)|\(episodeKey.rawValue)" }

    public let feedKey: FeedKey
    public let episodeKey: EpisodeKey
    public let title: String
    public let enclosureURL: String?
    public let durationMs: Int?
    public let favoritedAt: Date

    public init(
        feedKey: FeedKey,
        episodeKey: EpisodeKey,
        title: String,
        enclosureURL: String? = nil,
        durationMs: Int? = nil,
        favoritedAt: Date = Date()
    ) {
        self.feedKey = feedKey
        self.episodeKey = episodeKey
        self.title = title
        self.enclosureURL = enclosureURL
        self.durationMs = durationMs
        self.favoritedAt = favoritedAt
    }
}

public struct ListeningHistorySnapshot: Hashable, Sendable, Identifiable {
    public var id: String { compositeKey }
    public var compositeKey: String { "\(feedKey.rawValue)|\(episodeKey.rawValue)" }

    public let feedKey: FeedKey
    public let episodeKey: EpisodeKey
    public let title: String
    public let enclosureURL: String?
    public let durationMs: Int?
    public let lastListenedAt: Date
    public let isDeleted: Bool

    public init(
        feedKey: FeedKey,
        episodeKey: EpisodeKey,
        title: String,
        enclosureURL: String? = nil,
        durationMs: Int? = nil,
        lastListenedAt: Date = Date(),
        isDeleted: Bool = false
    ) {
        self.feedKey = feedKey
        self.episodeKey = episodeKey
        self.title = title
        self.enclosureURL = enclosureURL
        self.durationMs = durationMs
        self.lastListenedAt = lastListenedAt
        self.isDeleted = isDeleted
    }
}

public protocol FavoriteRepository: Sendable {
    func listFavorites() async throws -> [FavoriteSnapshot]
    func isFavorite(feedKey: FeedKey, episodeKey: EpisodeKey) async throws -> Bool
    func addFavorite(_ item: FavoriteSnapshot) async throws
    func removeFavorite(feedKey: FeedKey, episodeKey: EpisodeKey) async throws
    func removeAll(forFeedKey feedKey: FeedKey) async throws
}

public struct ListeningHistoryPage: Sendable {
    public let items: [ListeningHistorySnapshot]
    public let nextOffset: Int?

    public init(items: [ListeningHistorySnapshot], nextOffset: Int?) {
        self.items = items
        self.nextOffset = nextOffset
    }
}

public protocol ListeningHistoryRepository: Sendable {
    func listHistory(limit: Int) async throws -> [ListeningHistorySnapshot]
    func syncHistory() async throws -> [ListeningHistorySnapshot]
    func upsertHistory(_ item: ListeningHistorySnapshot) async throws
    func clearHistory() async throws
    func removeAll(forFeedKey feedKey: FeedKey) async throws
}

public extension ListeningHistoryRepository {
    func syncHistory() async throws -> [ListeningHistorySnapshot] {
        try await listHistory(limit: 0)
    }
}
