import Foundation
import Testing
@testable import LarkFMCore
@testable import LarkFMInfrastructure

/// Local hooks that fail podcast merge but succeed everything else.
struct FailingPodcastMergeLocal: SyncLocalActions {
    func prepareCycle(userID: String, since: Date?) async throws {}
    func mergePodcasts(_ rows: [[String: String]]) async throws {
        throw SyncBridgeError.mergeFailed(table: "podcasts", count: 1)
    }
    func mergeEpisodes(_ rows: [[String: String]]) async throws {}
    func mergeSubscriptions(_ rows: [[String: String]]) async throws {}
    func mergePlaybackHistory(_ rows: [[String: String]]) async throws {}
    func mergeFavorites(_ rows: [[String: String]]) async throws {}
    func mergeQueueItems(_ rows: [[String: String]]) async throws {}
    func podcastPushRows(since: Date?) async throws -> [[String: String]] { [] }
    func applyPodcastPushResults(_ results: [[String: String]]) async throws {}
    func episodePushRows(since: Date?) async throws -> [[String: String]] { [] }
    func applyEpisodePushResults(_ results: [[String: String]]) async throws {}
    func subscriptionPushRows(since: Date?) async throws -> [[String: String]] { [] }
    func noteSubscriptionsPushed(cloudPodcastIDs: [String]) async throws {}
    func historyPushRows(since: Date?) async throws -> [[String: String]] { [] }
    func applyHistoryPushResults(_ results: [[String: String]]) async throws {}
    func favoritePushRows(since: Date?) async throws -> [[String: String]] { [] }
    func applyFavoritePushResults(_ results: [[String: String]]) async throws {}
    func queuePushRows(since: Date?) async throws -> [[String: String]] { [] }
    func applyQueuePushResults(_ results: [[String: String]]) async throws {}
}

struct SyncEngineGapTests {
    @Test func mergeFailureContinuesPullAndPushWithoutAdvancingCursor() async throws {
        let remote = MockSyncRemote()
        let auth = FakeAuthClient()
        _ = try await auth.signInEmail(email: "a@b.c", password: "x")
        let store = InMemorySyncStore()
        let engine = SyncEngine(
            auth: auth,
            remote: remote,
            store: store,
            local: FailingPodcastMergeLocal()
        )
        let result = await engine.sync()
        #expect(result.pushStarted)
        #expect(result.failedSteps.contains("merge_podcasts"))
        #expect(result.status == .partial)
        #expect(!result.cursorAdvanced)
        #expect(result.stepsExecuted.contains("pull_queue_items"))
        #expect(!(await remote.pushCalls).isEmpty)
        #expect(try await store.getMeta(userID: auth.session!.userID, key: SyncMetaKey.lastSyncTimestamp) == nil)
    }

    @Test func clearUserSyncStateRemovesMetaAndTombstones() async throws {
        let auth = FakeAuthClient()
        _ = try await auth.signInEmail(email: "a@b.c", password: "x")
        let store = InMemorySyncStore()
        try await store.setMeta(userID: "user-1", key: SyncMetaKey.lastSyncTimestamp, value: "t")
        try await store.recordTombstone(kind: .favorite, cloudID: "ep-1", userID: "user-1")
        let engine = SyncEngine(auth: auth, remote: MockSyncRemote(), store: store)
        await engine.clearUserSyncState(userID: "user-1")
        #expect(try await store.getMeta(userID: "user-1", key: SyncMetaKey.lastSyncTimestamp) == nil)
        #expect(try await store.pendingTombstones(kind: .favorite, userID: "user-1").isEmpty)
    }

    @Test @MainActor func syncSchedulerPeriodicFiresTwiceWithShortInterval() async throws {
        let remote = MockSyncRemote()
        let auth = FakeAuthClient()
        _ = try await auth.signInEmail(email: "a@b.c", password: "x")
        let engine = SyncEngine(auth: auth, remote: remote, store: InMemorySyncStore())
        let scheduler = SyncScheduler(
            engine: engine,
            debounceInterval: 30,
            periodicInterval: 0.05
        )
        scheduler.startPeriodic()
        defer { scheduler.stopPeriodic() }
        try await waitUntilThrowing(timeout: 2) { scheduler.syncInvocationCount >= 2 }
    }
}
