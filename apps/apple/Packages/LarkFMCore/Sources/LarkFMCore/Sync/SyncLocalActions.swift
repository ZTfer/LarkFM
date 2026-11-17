import Foundation

/// Local merge/push hooks for SyncEngine (maps + user state).
///
/// Field names and conflict rules follow Flutter `SyncService` + `sync_mappers.dart`.
public protocol SyncLocalActions: Sendable {
    func prepareCycle(userID: String, since: Date?) async throws

    func mergePodcasts(_ rows: [[String: String]]) async throws
    func mergeEpisodes(_ rows: [[String: String]]) async throws
    func mergeSubscriptions(_ rows: [[String: String]]) async throws
    func mergePlaybackHistory(_ rows: [[String: String]]) async throws
    func mergeFavorites(_ rows: [[String: String]]) async throws
    func mergeQueueItems(_ rows: [[String: String]]) async throws

    func podcastPushRows(since: Date?) async throws -> [[String: String]]
    func applyPodcastPushResults(_ results: [[String: String]]) async throws
    func episodePushRows(since: Date?) async throws -> [[String: String]]
    func applyEpisodePushResults(_ results: [[String: String]]) async throws
    func subscriptionPushRows(since: Date?) async throws -> [[String: String]]
    func noteSubscriptionsPushed(cloudPodcastIDs: [String]) async throws
    func historyPushRows(since: Date?) async throws -> [[String: String]]
    func applyHistoryPushResults(_ results: [[String: String]]) async throws
    func favoritePushRows(since: Date?) async throws -> [[String: String]]
    func applyFavoritePushResults(_ results: [[String: String]]) async throws
    func queuePushRows(since: Date?) async throws -> [[String: String]]
    func applyQueuePushResults(_ results: [[String: String]]) async throws
}

/// No-op hooks for contract tests that only exercise remote call order.
public struct NoopSyncLocalActions: SyncLocalActions {
    public init() {}

    public func prepareCycle(userID: String, since: Date?) async throws {}
    public func mergePodcasts(_ rows: [[String: String]]) async throws {}
    public func mergeEpisodes(_ rows: [[String: String]]) async throws {}
    public func mergeSubscriptions(_ rows: [[String: String]]) async throws {}
    public func mergePlaybackHistory(_ rows: [[String: String]]) async throws {}
    public func mergeFavorites(_ rows: [[String: String]]) async throws {}
    public func mergeQueueItems(_ rows: [[String: String]]) async throws {}

    public func podcastPushRows(since: Date?) async throws -> [[String: String]] { [] }
    public func applyPodcastPushResults(_ results: [[String: String]]) async throws {}
    public func episodePushRows(since: Date?) async throws -> [[String: String]] { [] }
    public func applyEpisodePushResults(_ results: [[String: String]]) async throws {}
    public func subscriptionPushRows(since: Date?) async throws -> [[String: String]] { [] }
    public func noteSubscriptionsPushed(cloudPodcastIDs: [String]) async throws {}
    public func historyPushRows(since: Date?) async throws -> [[String: String]] { [] }
    public func applyHistoryPushResults(_ results: [[String: String]]) async throws {}
    public func favoritePushRows(since: Date?) async throws -> [[String: String]] { [] }
    public func applyFavoritePushResults(_ results: [[String: String]]) async throws {}
    public func queuePushRows(since: Date?) async throws -> [[String: String]] { [] }
    public func applyQueuePushResults(_ results: [[String: String]]) async throws {}
}
