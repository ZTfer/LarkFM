import Foundation

/// Optional local merge/push hooks for SyncEngine (maps + user state).
public protocol SyncLocalActions: Sendable {
    func mergePodcasts(_ rows: [[String: String]]) async throws
    func mergeEpisodes(_ rows: [[String: String]]) async throws
    func mergeSubscriptions(_ rows: [[String: String]]) async throws
    func mergePlaybackHistory(_ rows: [[String: String]]) async throws
    func mergeFavorites(_ rows: [[String: String]]) async throws
    func mergeQueueItems(_ rows: [[String: String]]) async throws

    func podcastPushRows() async throws -> [[String: String]]
    func applyPodcastPushResults(_ results: [[String: String]]) async throws
    func episodePushRows() async throws -> [[String: String]]
    func applyEpisodePushResults(_ results: [[String: String]]) async throws
    func subscriptionPushRows() async throws -> [[String: String]]
    func historyPushRows() async throws -> [[String: String]]
    func favoritePushRows() async throws -> [[String: String]]
    func queuePushRows() async throws -> [[String: String]]
}

/// No-op hooks for contract tests that only exercise remote call order.
public struct NoopSyncLocalActions: SyncLocalActions {
    public init() {}

    public func mergePodcasts(_ rows: [[String: String]]) async throws {}
    public func mergeEpisodes(_ rows: [[String: String]]) async throws {}
    public func mergeSubscriptions(_ rows: [[String: String]]) async throws {}
    public func mergePlaybackHistory(_ rows: [[String: String]]) async throws {}
    public func mergeFavorites(_ rows: [[String: String]]) async throws {}
    public func mergeQueueItems(_ rows: [[String: String]]) async throws {}

    public func podcastPushRows() async throws -> [[String: String]] { [] }
    public func applyPodcastPushResults(_ results: [[String: String]]) async throws {}
    public func episodePushRows() async throws -> [[String: String]] { [] }
    public func applyEpisodePushResults(_ results: [[String: String]]) async throws {}
    public func subscriptionPushRows() async throws -> [[String: String]] { [] }
    public func historyPushRows() async throws -> [[String: String]] { [] }
    public func favoritePushRows() async throws -> [[String: String]] { [] }
    public func queuePushRows() async throws -> [[String: String]] { [] }
}
