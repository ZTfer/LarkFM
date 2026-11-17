import Foundation

public enum SyncResultStatus: String, Sendable, Equatable {
    case success
    case partial
    case pullFailed
    case skipped
    case failed
}

public struct SyncResult: Sendable, Equatable {
    public var status: SyncResultStatus
    public var failedSteps: [String]
    public var completedAt: Date?
    public var error: String?
    public var pushStarted: Bool
    public var pullSince: Date?
    public var stepsExecuted: [String]

    public init(
        status: SyncResultStatus,
        failedSteps: [String] = [],
        completedAt: Date? = nil,
        error: String? = nil,
        pushStarted: Bool = false,
        pullSince: Date? = nil,
        stepsExecuted: [String] = []
    ) {
        self.status = status
        self.failedSteps = failedSteps
        self.completedAt = completedAt
        self.error = error
        self.pushStarted = pushStarted
        self.pullSince = pullSince
        self.stepsExecuted = stepsExecuted
    }

    public var cursorAdvanced: Bool { status == .success }
}

public enum SyncTombstoneKind: String, Sendable {
    case subscription
    case favorite
    case queue
}

public enum SyncMetaKey {
    public static let lastSyncTimestamp = "last_sync_timestamp"
}

public struct CloudPodcastMap: Sendable, Equatable {
    public var feedKey: FeedKey
    public var cloudPodcastID: String
    public var feedURL: String?
    public var updatedAt: Date

    public init(feedKey: FeedKey, cloudPodcastID: String, feedURL: String? = nil, updatedAt: Date = Date()) {
        self.feedKey = feedKey
        self.cloudPodcastID = cloudPodcastID
        self.feedURL = feedURL
        self.updatedAt = updatedAt
    }
}

public struct CloudEpisodeMap: Sendable, Equatable {
    public var feedKey: FeedKey
    public var episodeKey: EpisodeKey
    public var cloudEpisodeID: String
    public var cloudPodcastID: String
    public var updatedAt: Date

    public init(
        feedKey: FeedKey,
        episodeKey: EpisodeKey,
        cloudEpisodeID: String,
        cloudPodcastID: String,
        updatedAt: Date = Date()
    ) {
        self.feedKey = feedKey
        self.episodeKey = episodeKey
        self.cloudEpisodeID = cloudEpisodeID
        self.cloudPodcastID = cloudPodcastID
        self.updatedAt = updatedAt
    }

    public var compositeKey: String { "\(feedKey.rawValue)|\(episodeKey.rawValue)" }
}

public struct AuthSession: Sendable, Equatable {
    public var userID: String
    public var email: String
    public var accessToken: String
    public var refreshToken: String
    public var expiresAt: Date

    public init(
        userID: String,
        email: String,
        accessToken: String,
        refreshToken: String = "",
        expiresAt: Date = .distantFuture
    ) {
        self.userID = userID
        self.email = email
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
    }
}

/// Persists cloud identity maps, tombstones, and sync cursor.
public protocol SyncStore: Sendable {
    func upsertPodcastMap(_ map: CloudPodcastMap) async throws
    func fetchPodcastMap(feedKey: FeedKey) async throws -> CloudPodcastMap?
    func fetchPodcastMap(cloudID: String) async throws -> CloudPodcastMap?
    func upsertEpisodeMap(_ map: CloudEpisodeMap) async throws
    func fetchEpisodeMap(compositeKey: String) async throws -> CloudEpisodeMap?
    func fetchEpisodeMap(cloudID: String) async throws -> CloudEpisodeMap?

    func recordTombstone(kind: SyncTombstoneKind, cloudID: String, userID: String) async throws
    func pendingTombstones(kind: SyncTombstoneKind, userID: String) async throws -> [String]
    func resolveTombstones(kind: SyncTombstoneKind, userID: String, cloudIDs: [String]) async throws
    func clearTombstones(userID: String) async throws

    func getMeta(userID: String, key: String) async throws -> String?
    func setMeta(userID: String, key: String, value: String) async throws
    func clearMeta(userID: String) async throws
}
