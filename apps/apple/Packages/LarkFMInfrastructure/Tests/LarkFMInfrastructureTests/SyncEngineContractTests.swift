import Foundation
import LarkFMCore
import Testing
@testable import LarkFMInfrastructure

struct SyncEngineContractTests {
    @Test func firstFullSyncContract() async throws {
        let expected = try loadExpected("first-full-sync")
        let remote = MockSyncRemote()
        let auth = FakeAuthClient()
        _ = try await auth.signInEmail(email: "a@b.c", password: "x")
        let engine = SyncEngine(auth: auth, remote: remote, store: InMemorySyncStore())
        let result = await engine.sync()
        #expect(result.status == .success)
        #expect(result.cursorAdvanced)
        #expect(result.pushStarted)
        #expect(await remote.pullCalls == (expected["pullSteps"] as? [String] ?? []))
        #expect(await remote.pushCalls == (expected["pushSteps"] as? [String] ?? []))
    }

    @Test func incrementalOverlapContract() async throws {
        let expected = try loadExpected("incremental-overlap")
        let remote = MockSyncRemote()
        let auth = FakeAuthClient()
        _ = try await auth.signInEmail(email: "a@b.c", password: "x")
        let store = InMemorySyncStore()
        let last = Date(timeIntervalSince1970: 1_735_732_800) // 2025-01-01-ish fixed
        let overlapMinutes = (expected["cursorOverlapMinutes"] as? Double) ?? 2
        let stamp: String = {
            let f = ISO8601DateFormatter()
            f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            return f.string(from: last)
        }()
        try await store.setMeta(
            userID: auth.session!.userID,
            key: SyncMetaKey.lastSyncTimestamp,
            value: stamp
        )
        let engine = SyncEngine(auth: auth, remote: remote, store: store)
        let result = await engine.sync()
        #expect(result.status == .success)
        let want = last.addingTimeInterval(-overlapMinutes * 60)
        let since = await remote.lastSince
        #expect(since != nil)
        #expect(abs((since?.timeIntervalSince1970 ?? 0) - want.timeIntervalSince1970) < 0.5)
    }

    @Test func pullFailSkipsPushContract() async throws {
        let remote = MockSyncRemote()
        await remote.setFailPullStep("pull_favorites")
        let auth = FakeAuthClient()
        _ = try await auth.signInEmail(email: "a@b.c", password: "x")
        let engine = SyncEngine(auth: auth, remote: remote, store: InMemorySyncStore())
        let result = await engine.sync()
        #expect(result.status == .pullFailed)
        #expect(!result.pushStarted)
        #expect(!result.cursorAdvanced)
        #expect(await remote.pushCalls.isEmpty)
    }

    @Test func tombstoneDeletePropagateContract() async throws {
        let remote = MockSyncRemote()
        let auth = FakeAuthClient()
        _ = try await auth.signInEmail(email: "a@b.c", password: "x")
        let store = InMemorySyncStore()
        try await store.recordTombstone(kind: .favorite, cloudID: "ep-cloud-1", userID: auth.session!.userID)
        let engine = SyncEngine(auth: auth, remote: remote, store: store)
        let result = await engine.sync()
        #expect(result.status == .success)
        #expect(await remote.deletedFavorites == ["ep-cloud-1"])
        let pending = try await store.pendingTombstones(kind: .favorite, userID: auth.session!.userID)
        #expect(pending.isEmpty)
    }

    @Test func skippedWhenLoggedOut() async {
        let engine = SyncEngine(auth: FakeAuthClient(), remote: MockSyncRemote(), store: InMemorySyncStore())
        let result = await engine.sync()
        #expect(result.status == .skipped)
    }

    @Test func configPlaceholder() {
        let cfg = SupabaseConfig(url: "https://your_project.supabase.co", anonKey: "placeholder")
        #expect(!cfg.isConfigured)
    }
}

private func loadExpected(_ caseID: String) throws -> [String: Any] {
    let url = try contractsCaseURL(caseID).appendingPathComponent("expected.json")
    let data = try Data(contentsOf: url)
    guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
        throw SyncAuthError.decoding
    }
    return obj
}

private func contractsCaseURL(_ caseID: String) throws -> URL {
    // …/apps/apple/Packages/LarkFMInfrastructure/Tests/.../SyncEngineContractTests.swift
    // → repo root → packages/contracts/sync/native-v1/cases/<id>
    let thisFile = URL(fileURLWithPath: #filePath)
    let root = thisFile
        .deletingLastPathComponent() // SyncEngineContractTests.swift dir
        .deletingLastPathComponent() // LarkFMInfrastructureTests
        .deletingLastPathComponent() // Tests
        .deletingLastPathComponent() // LarkFMInfrastructure
        .deletingLastPathComponent() // Packages
        .deletingLastPathComponent() // apple
        .deletingLastPathComponent() // apps
    return root
        .appendingPathComponent("packages/contracts/sync/native-v1/cases")
        .appendingPathComponent(caseID)
}
