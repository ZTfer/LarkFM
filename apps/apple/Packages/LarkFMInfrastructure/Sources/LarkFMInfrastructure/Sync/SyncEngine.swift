import Foundation
import LarkFMCore
import os

/// Flutter-aligned pull-then-push sync cycle (sync/native-v1).
public actor SyncEngine {
    public static let cursorOverlap: TimeInterval = 120

    private let auth: any AuthClient
    private let remote: any SyncRemote
    private let store: any SyncStore
    private let local: any SyncLocalActions
    private var lastKnownUserID: String?
    private var syncing = false
    private var suspended = false
    private var stopWaiters: [CheckedContinuation<Void, Never>] = []
    private var cursorKey: String {
        remote is any SnapshotSyncRemote ? "native_snapshot_timestamp" : SyncMetaKey.lastSyncTimestamp
    }
    private let logger = Logger(subsystem: "studio.mellowbit.larkfm", category: "sync")

    public init(
        auth: any AuthClient,
        remote: any SyncRemote,
        store: any SyncStore,
        local: any SyncLocalActions = NoopSyncLocalActions()
    ) {
        self.auth = auth
        self.remote = remote
        self.store = store
        self.local = local
        self.lastKnownUserID = auth.session?.userID
    }

    public func sync() async -> SyncResult {
        if syncing || suspended || Task.isCancelled {
            return SyncResult(status: .skipped)
        }
        syncing = true
        defer {
            syncing = false
            for waiter in stopWaiters { waiter.resume() }
            stopWaiters.removeAll()
        }

        guard auth.isConfigured else {
            return SyncResult(status: .skipped, error: "supabase not configured")
        }
        let sess: AuthSession
        do {
            guard let active = try await auth.validSession(), !active.userID.isEmpty else {
                return SyncResult(status: .skipped, error: "Sign in to sync.")
            }
            sess = active
            lastKnownUserID = active.userID
        } catch SyncAuthError.sessionExpired {
            return SyncResult(status: .failed, error: "Your session expired. Sign in again to sync.")
        } catch {
            return SyncResult(status: .failed, error: "Could not refresh your session. Try again.")
        }
        guard !suspended, !Task.isCancelled else { return SyncResult(status: .skipped) }

        let cycleStartedAt = Date()
        logger.info("🔄 [SYNC] Starting sync...")
        var result = SyncResult(status: .success)
        try? await remote.ensureProfile(userID: sess.userID, email: sess.email)

        var since: Date?
        if let raw = try? await store.getMeta(userID: sess.userID, key: cursorKey),
           let last = parseTimestamp(raw)
        {
            since = last.addingTimeInterval(-Self.cursorOverlap)
            result.pullSince = since
        }

        let snapshot: SyncPullSnapshot?
        do {
            snapshot = try await (remote as? any SnapshotSyncRemote)?.fetchSnapshot(since: since)
            if let snapshot { try await remapLegacyTombstones(snapshot, userID: sess.userID) }
        } catch {
            return pullFailed(&result, step: "pull_snapshot", error: error)
        }

        do {
            try await local.prepareCycle(userID: sess.userID, since: since)
        } catch {
            return pullFailed(&result, step: "prepare_cycle", error: error)
        }

        do {
            result.stepsExecuted.append("pull_podcasts")
            let rows = if let snapshot { snapshot.podcasts } else { try await remote.fetchPodcasts(updatedAfter: since) }
            await runStep(name: "merge_podcasts", into: &result, recordExecution: false) {
                try await self.local.mergePodcasts(rows)
            }
        } catch {
            return pullFailed(&result, step: "pull_podcasts", error: error)
        }

        do {
            result.stepsExecuted.append("pull_episodes")
            let rows = if let snapshot { snapshot.episodes } else { try await remote.fetchEpisodes(updatedAfter: since) }
            await runStep(name: "merge_episodes", into: &result, recordExecution: false) {
                try await self.local.mergeEpisodes(rows)
            }
        } catch {
            return pullFailed(&result, step: "pull_episodes", error: error)
        }

        do {
            result.stepsExecuted.append("pull_subscriptions")
            let rows = if let snapshot { snapshot.subscriptions } else { try await remote.fetchSubscriptions() }
            await runStep(name: "merge_subscriptions", into: &result, recordExecution: false) {
                try await self.local.mergeSubscriptions(rows)
            }
        } catch {
            return pullFailed(&result, step: "pull_subscriptions", error: error)
        }

        do {
            result.stepsExecuted.append("pull_playback_history")
            let rows = if let snapshot { snapshot.history } else { try await remote.fetchPlaybackHistory(updatedAfter: since) }
            await runStep(name: "merge_playback_history", into: &result, recordExecution: false) {
                try await self.local.mergePlaybackHistory(rows)
            }
        } catch {
            return pullFailed(&result, step: "pull_playback_history", error: error)
        }

        do {
            result.stepsExecuted.append("pull_favorites")
            let rows = if let snapshot { snapshot.favorites } else { try await remote.fetchFavorites(updatedAfter: since) }
            await runStep(name: "merge_favorites", into: &result, recordExecution: false) {
                try await self.local.mergeFavorites(rows)
            }
        } catch {
            return pullFailed(&result, step: "pull_favorites", error: error)
        }

        do {
            result.stepsExecuted.append("pull_queue_items")
            let rows = if let snapshot { snapshot.queue } else { try await remote.fetchQueueItems() }
            await runStep(name: "merge_queue_items", into: &result, recordExecution: false) {
                try await self.local.mergeQueueItems(rows)
            }
        } catch {
            return pullFailed(&result, step: "pull_queue_items", error: error)
        }

        guard !suspended, !Task.isCancelled else { return SyncResult(status: .skipped) }
        result.pushStarted = true

        await runStep(name: "push_podcasts", into: &result) {
            let rows = try await self.local.podcastPushRows(since: since)
            let results = try await self.remote.upsertPodcasts(rows)
            try await self.local.applyPodcastPushResults(results)
        }
        await runStep(name: "push_episodes", into: &result) {
            let rows = try await self.local.episodePushRows(since: since)
            let results = try await self.remote.upsertEpisodes(rows)
            try await self.local.applyEpisodePushResults(results)
        }
        await runStep(name: "push_subscriptions", into: &result) {
            try await self.pushDeletes(kind: .subscription, userID: sess.userID, delete: self.remote.deleteSubscription)
            let rows = try await self.local.subscriptionPushRows(since: since)
            try await self.remote.upsertSubscriptions(rows)
            let cloudIDs = rows.compactMap { $0[SyncCloudCodec.podcastID] }
            try await self.local.noteSubscriptionsPushed(cloudPodcastIDs: cloudIDs)
        }
        await runStep(name: "push_playback_history", into: &result) {
            let rows = try await self.local.historyPushRows(since: since)
            let results = try await self.remote.upsertPlaybackHistory(rows)
            try await self.local.applyHistoryPushResults(results)
        }
        await runStep(name: "push_favorites", into: &result) {
            try await self.pushDeletes(kind: .favorite, userID: sess.userID, delete: self.remote.deleteFavorite)
            let rows = try await self.local.favoritePushRows(since: since)
            let results = try await self.remote.upsertFavorites(rows)
            try await self.local.applyFavoritePushResults(results)
        }
        await runStep(name: "push_queue_items", into: &result) {
            try await self.pushDeletes(kind: .queue, userID: sess.userID, delete: self.remote.deleteQueueItem)
            let rows = try await self.local.queuePushRows(since: since)
            let results = try await self.remote.upsertQueueItems(rows)
            try await self.local.applyQueuePushResults(results)
        }

        if result.failedSteps.isEmpty {
            do {
                try await store.setMeta(
                    userID: sess.userID,
                    key: cursorKey,
                    value: formatTimestamp(snapshot?.capturedAt ?? cycleStartedAt)
                )
                result.completedAt = Date()
                result.status = .success
                logger.info("✅ [SYNC] Sync completed")
            } catch {
                result.failedSteps.append("save_cursor")
                result.error = String(describing: error)
            }
        }
        if !result.failedSteps.isEmpty {
            result.status = .partial
            logger.warning("⚠️ [SYNC] Sync finished with step failures; lastSyncTime not advanced")
        }
        return result
    }

    /// Retires this engine before its backing library is closed.
    public func shutdown() async {
        suspended = true
        if syncing {
            await withCheckedContinuation { stopWaiters.append($0) }
        }
    }

    public func lastSyncTime() async -> Date? {
        guard let sess = auth.session else { return nil }
        guard let raw = try? await store.getMeta(userID: sess.userID, key: cursorKey) else {
            return nil
        }
        return parseTimestamp(raw)
    }

    public func clearUserSyncState(userID: String) async {
        try? await store.clearTombstones(userID: userID)
        try? await store.clearMeta(userID: userID)
    }

    public func recordFavoriteTombstone(cloudEpisodeID: String) async throws {
        guard let userID = auth.session?.userID ?? lastKnownUserID else { return }
        try await store.recordTombstone(kind: .favorite, cloudID: cloudEpisodeID, userID: userID)
    }

    public func recordSubscriptionTombstone(cloudPodcastID: String) async throws {
        guard let userID = auth.session?.userID ?? lastKnownUserID else { return }
        try await store.recordTombstone(kind: .subscription, cloudID: cloudPodcastID, userID: userID)
    }

    public func recordQueueTombstone(cloudEpisodeID: String) async throws {
        guard let userID = auth.session?.userID ?? lastKnownUserID else { return }
        try await store.recordTombstone(kind: .queue, cloudID: cloudEpisodeID, userID: userID)
    }

    private func pullFailed(_ result: inout SyncResult, step: String, error: Error) -> SyncResult {
        logger.error("[SYNC] Pull step \(step, privacy: .public) failed; aborting pull and push: \(String(describing: error), privacy: .public)")
        logger.warning("⚠️ [SYNC] Pull failed; skipping push to avoid overwriting cloud data")
        result.status = .pullFailed
        result.failedSteps.append(step)
        result.error = String(describing: error)
        result.pushStarted = false
        return result
    }

    private func runStep(
        name: String,
        into result: inout SyncResult,
        recordExecution: Bool = true,
        _ body: () async throws -> Void
    ) async {
        if recordExecution { result.stepsExecuted.append(name) }
        do {
            try await body()
        } catch {
            logger.error("[SYNC] Step \(name, privacy: .public) failed, continuing: \(String(describing: error), privacy: .public)")
            result.failedSteps.append(name)
            if result.error == nil { result.error = String(describing: error) }
            result.status = .partial
        }
    }

    private func remapLegacyTombstones(_ snapshot: SyncPullSnapshot, userID: String) async throws {
        let podcastAliases = legacyAliases(snapshot.podcasts)
        if !podcastAliases.isEmpty {
            let known = try await store.lastPushedSubscriptionIDs(userID: userID)
            let remapped = Set(known.map { podcastAliases[$0] ?? $0 })
            if remapped != known {
                try await store.saveLastPushedSubscriptionIDs(remapped, userID: userID)
            }
        }
        let catalog = [(SyncTombstoneKind.subscription, snapshot.podcasts),
                       (.favorite, snapshot.episodes), (.queue, snapshot.episodes)]
        for (kind, rows) in catalog {
            let aliases = legacyAliases(rows)
            guard !aliases.isEmpty else { continue }
            let pending = try await store.pendingTombstones(kind: kind, userID: userID)
            for oldID in pending {
                guard let id = aliases[oldID] else { continue }
                try await store.recordTombstone(kind: kind, cloudID: id, userID: userID)
                try await store.resolveTombstones(kind: kind, userID: userID, cloudIDs: [oldID])
            }
        }
    }

    private func legacyAliases(_ rows: [[String: String]]) -> [String: String] {
        Dictionary(rows.compactMap { row -> (String, String)? in
            guard let oldID = row["legacy_id"], let id = row["id"], oldID != id else { return nil }
            return (oldID, id)
        }, uniquingKeysWith: { first, _ in first })
    }

    private func pushDeletes(
        kind: SyncTombstoneKind,
        userID: String,
        delete: (String) async throws -> Void
    ) async throws {
        let pending = try await store.pendingTombstones(kind: kind, userID: userID)
        for id in pending {
            try await delete(id)
        }
        try await store.resolveTombstones(kind: kind, userID: userID, cloudIDs: pending)
    }

    private func parseTimestamp(_ raw: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = fractional.date(from: raw) { return d }
        return ISO8601DateFormatter().date(from: raw)
    }

    private func formatTimestamp(_ date: Date) -> String {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.string(from: date)
    }
}
