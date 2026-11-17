import Foundation

/// Flutter-aligned remote table access (PostgREST / mock).
/// Row maps stay stringly-typed for PostgREST JSON; live client may widen later.
public protocol SyncRemote: Sendable {
    func ensureProfile(userID: String, email: String) async throws
    func fetchPodcasts(updatedAfter since: Date?) async throws -> [[String: String]]
    func fetchEpisodes(updatedAfter since: Date?) async throws -> [[String: String]]
    func fetchSubscriptions() async throws -> [[String: String]]
    func fetchPlaybackHistory(updatedAfter since: Date?) async throws -> [[String: String]]
    func fetchFavorites(updatedAfter since: Date?) async throws -> [[String: String]]
    func fetchQueueItems() async throws -> [[String: String]]

    func upsertPodcasts(_ rows: [[String: String]]) async throws -> [[String: String]]
    func upsertEpisodes(_ rows: [[String: String]]) async throws -> [[String: String]]
    func upsertSubscriptions(_ rows: [[String: String]]) async throws
    func upsertPlaybackHistory(_ rows: [[String: String]]) async throws -> [[String: String]]
    func upsertFavorites(_ rows: [[String: String]]) async throws -> [[String: String]]
    func upsertQueueItems(_ rows: [[String: String]]) async throws -> [[String: String]]

    func deleteSubscription(id: String) async throws
    func deleteFavorite(id: String) async throws
    func deleteQueueItem(id: String) async throws
}

public enum SyncRemoteError: Error, Sendable, Equatable {
    case forcedFailure(String)
}
