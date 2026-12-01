import Foundation

/// Flutter-aligned push/pull conflict helpers (`SyncService._changedSince` / content LWW).
public enum SyncConflictPolicy: Sendable {
    /// Push when never uploaded, or content timestamp moved past the sync cursor.
    public static func changedSince(cloudID: String?, updatedAt: Date?, since: Date?) -> Bool {
        if cloudID == nil || cloudID?.isEmpty == true { return true }
        guard let since else { return true }
        guard let updatedAt else { return true }
        return updatedAt.timeIntervalSince1970 > since.timeIntervalSince1970
    }

    /// Prefer cloud when its content timestamp is strictly after local.
    public static func cloudContentWins(cloud: Date?, local: Date?) -> Bool {
        guard let cloud else { return false }
        guard let local else { return true }
        return cloud.timeIntervalSince1970 > local.timeIntervalSince1970
    }

    /// Deterministic itunes_id for native-originated feeds (upsert conflict key).
    public static func syntheticItunesID(for feedKey: FeedKey) -> String {
        "fk:\(feedKey.rawValue)"
    }

    public static func feedKey(fromSyntheticItunesID raw: String) -> FeedKey? {
        let prefix = raw.hasPrefix("lfm:") ? "lfm:" : "fk:"
        guard raw.hasPrefix(prefix) else { return nil }
        let key = String(raw.dropFirst(prefix.count))
        guard !key.isEmpty else { return nil }
        return FeedKey(rawValue: key)
    }
}
