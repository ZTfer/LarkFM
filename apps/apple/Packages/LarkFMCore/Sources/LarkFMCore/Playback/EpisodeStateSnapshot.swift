import Foundation

public struct EpisodeStateSnapshot: Hashable, Sendable, Identifiable {
    public var id: String { compositeKey }

    public let feedKey: FeedKey
    public let episodeKey: EpisodeKey
    public let positionMs: Int
    public let durationMs: Int?
    public let isCompleted: Bool
    public let lastPlayedAt: Date
    /// Denormalized for restore UI / reloading the player without a second catalog join.
    public let title: String
    public let enclosureURL: String?

    public var compositeKey: String { "\(feedKey.rawValue)|\(episodeKey.rawValue)" }

    public init(
        feedKey: FeedKey,
        episodeKey: EpisodeKey,
        positionMs: Int,
        durationMs: Int? = nil,
        isCompleted: Bool = false,
        lastPlayedAt: Date = Date(),
        title: String = "",
        enclosureURL: String? = nil
    ) {
        self.feedKey = feedKey
        self.episodeKey = episodeKey
        self.positionMs = max(0, positionMs)
        self.durationMs = durationMs
        self.isCompleted = isCompleted
        self.lastPlayedAt = lastPlayedAt
        self.title = title
        self.enclosureURL = enclosureURL
    }
}

public protocol EpisodeStateRepository: Sendable {
    func upsertProgress(_ snapshot: EpisodeStateSnapshot) async throws
    func fetchState(feedKey: FeedKey, episodeKey: EpisodeKey) async throws -> EpisodeStateSnapshot?
    func fetchMostRecentlyPlayed() async throws -> EpisodeStateSnapshot?
    func listResumableStates(limit: Int, offset: Int) async throws -> [EpisodeStateSnapshot]
    func markCompleted(feedKey: FeedKey, episodeKey: EpisodeKey) async throws
    func markUnplayed(feedKey: FeedKey, episodeKey: EpisodeKey) async throws
}

/// Progress persistence helpers shared by controllers and tests.
public enum PlaybackProgressPolicy: Sendable {
    public static func isFinished(positionMs: Int, durationMs: Int?) -> Bool {
        guard let durationMs, durationMs > 0, positionMs >= 0, positionMs <= durationMs else {
            return false
        }
        if durationMs <= 300_000 {
            return Double(positionMs) / Double(durationMs) >= 0.95
        }
        return durationMs - positionMs <= 60_000
    }

    public static let throttleInterval: TimeInterval = 5

    /// Whether a periodic tick should write, given last successful persist time.
    public static func shouldThrottlePersist(
        now: Date,
        lastPersistedAt: Date?
    ) -> Bool {
        guard let lastPersistedAt else { return true }
        return now.timeIntervalSince(lastPersistedAt) >= throttleInterval
    }
}
