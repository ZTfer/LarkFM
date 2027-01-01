import Foundation
import Testing
@testable import LarkFMCore
@testable import LarkFMInfrastructure

struct SyncSchedulerAndJSONCodecTests {
    @Test func remoteJSONCodecRoundTripsArraysAndScalars() {
        let arrayRaw = SyncRemoteJSONCodec.stringify(["https://a.example/feed", "https://b.example/feed"])
        #expect(arrayRaw.contains("a.example"))
        let decoded = SyncRemoteJSONCodec.jsonValue(arrayRaw)
        #expect((decoded as? [Any])?.count == 2)

        #expect(SyncRemoteJSONCodec.jsonValue("true") as? Bool == true)
        #expect(SyncRemoteJSONCodec.jsonValue("false") as? Bool == false)
        #expect(SyncRemoteJSONCodec.jsonValue("42") as? Int == 42)
        #expect(SyncRemoteJSONCodec.stringify(true) == "true")
        #expect(SyncRemoteJSONCodec.stringify(12) == "12")
        #expect(SyncRemoteJSONCodec.stringify(NSNull()) == "")
    }

    @Test @MainActor func syncSchedulerDebounceCollapsesRapidRequests() async throws {
        let remote = MockSyncRemote()
        let auth = FakeAuthClient()
        _ = try await auth.signInEmail(email: "a@b.c", password: "x")
        let engine = SyncEngine(auth: auth, remote: remote, store: InMemorySyncStore())
        let scheduler = SyncScheduler(
            engine: engine,
            debounceInterval: 0.05,
            periodicInterval: 3600
        )

        scheduler.requestSync()
        scheduler.requestSync()
        scheduler.requestSync()
        // Parallel suites can delay MainActor; wait until the debounce fires.
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(2))
        while scheduler.syncInvocationCount == 0 && clock.now < deadline {
            try await clock.sleep(for: .milliseconds(20))
        }
        #expect(scheduler.syncInvocationCount == 1)
        let pulls = await remote.pullCalls
        #expect(!pulls.isEmpty)
    }

    @Test @MainActor func syncNowRunsImmediatelyWithoutDebounce() async throws {
        let remote = MockSyncRemote()
        let auth = FakeAuthClient()
        _ = try await auth.signInEmail(email: "a@b.c", password: "x")
        let engine = SyncEngine(auth: auth, remote: remote, store: InMemorySyncStore())
        let scheduler = SyncScheduler(
            engine: engine,
            debounceInterval: 30,
            periodicInterval: 3600
        )
        let result = await scheduler.syncNow()
        #expect(result.status == .success)
        #expect(scheduler.syncInvocationCount == 1)
    }
}
