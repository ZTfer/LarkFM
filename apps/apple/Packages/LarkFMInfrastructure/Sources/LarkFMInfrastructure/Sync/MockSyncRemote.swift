import Foundation

/// In-memory remote for sync/native-v1 contract tests.
public actor MockSyncRemote: SyncRemote {
    public var failPullStep: String?
    public private(set) var pullCalls: [String] = []
    public private(set) var pushCalls: [String] = []
    public private(set) var lastSince: Date?
    public private(set) var deletedFavorites: [String] = []
    public private(set) var profileEnsured = false

    public init() {}

    public func setFailPullStep(_ step: String?) {
        failPullStep = step
    }

    public func ensureProfile(userID: String, email: String) async throws {
        profileEnsured = true
    }

    private func notePull(_ step: String, since: Date?) throws {
        pullCalls.append(step)
        if let since {
            lastSince = since
        }
        if failPullStep == step {
            throw SyncRemoteError.forcedFailure(step)
        }
    }

    public func fetchPodcasts(updatedAfter since: Date?) async throws -> [[String: String]] {
        try notePull("pull_podcasts", since: since)
        return []
    }

    public func fetchEpisodes(updatedAfter since: Date?) async throws -> [[String: String]] {
        try notePull("pull_episodes", since: since)
        return []
    }

    public func fetchSubscriptions() async throws -> [[String: String]] {
        try notePull("pull_subscriptions", since: nil)
        return []
    }

    public func fetchPlaybackHistory(updatedAfter since: Date?) async throws -> [[String: String]] {
        try notePull("pull_playback_history", since: since)
        return []
    }

    public func fetchFavorites(updatedAfter since: Date?) async throws -> [[String: String]] {
        try notePull("pull_favorites", since: since)
        return []
    }

    public func fetchQueueItems() async throws -> [[String: String]] {
        try notePull("pull_queue_items", since: nil)
        return []
    }

    public func upsertPodcasts(_ rows: [[String: String]]) async throws -> [[String: String]] {
        pushCalls.append("push_podcasts")
        return rows
    }

    public func upsertEpisodes(_ rows: [[String: String]]) async throws -> [[String: String]] {
        pushCalls.append("push_episodes")
        return rows
    }

    public func upsertSubscriptions(_ rows: [[String: String]]) async throws {
        pushCalls.append("push_subscriptions")
    }

    public func upsertPlaybackHistory(_ rows: [[String: String]]) async throws -> [[String: String]] {
        pushCalls.append("push_playback_history")
        return rows
    }

    public func upsertFavorites(_ rows: [[String: String]]) async throws -> [[String: String]] {
        pushCalls.append("push_favorites")
        return rows
    }

    public func upsertQueueItems(_ rows: [[String: String]]) async throws -> [[String: String]] {
        pushCalls.append("push_queue_items")
        return rows
    }

    public func deleteSubscription(id: String) async throws {}

    public func deleteFavorite(id: String) async throws {
        deletedFavorites.append(id)
    }

    public func deleteQueueItem(id: String) async throws {}
}
