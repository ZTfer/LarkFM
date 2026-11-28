import Foundation
import Testing
import LarkFMCore
@testable import LarkFMInfrastructure

@MainActor
final class ThrowingPlaybackEngine: PlaybackEngine {
    var boundSessionID: PlaybackSessionID?
    var onPositionMs: ((Int, PlaybackSessionID) -> Void)?
    var onStatus: ((PlaybackStatus, PlaybackSessionID) -> Void)?
    var onEnded: ((PlaybackSessionID) -> Void)?

    var positionMs: Int = 0
    var durationMs: Int?
    private(set) var isPlaying = false
    var shouldFailLoad = true
    private var rate: Float = 1

    func load(url: URL, sessionID: PlaybackSessionID) async throws {
        boundSessionID = sessionID
        onStatus?(.loading, sessionID)
        if shouldFailLoad {
            throw DownloadTransportError.network("load failed")
        }
        onStatus?(.paused, sessionID)
    }

    func play() {
        isPlaying = true
        if let session = boundSessionID { onStatus?(.playing, session) }
    }

    func pause() {
        isPlaying = false
        if let session = boundSessionID { onStatus?(.paused, session) }
    }

    func seek(toMs positionMs: Int) async -> Bool {
        self.positionMs = max(0, positionMs)
        return true
    }
    func stop() {
        isPlaying = false
        boundSessionID = nil
    }

    func setRate(_ rate: Float) { self.rate = rate }
    func currentRate() -> Float { rate }
    func currentPositionMs() -> Int { positionMs }
    func currentDurationMs() -> Int? { durationMs }
}

@Suite(.serialized)
struct PlaybackBoundaryTests {
    @Test @MainActor func loadFailureSetsFailedStatusAndRetryWorks() async throws {
        let engine = ThrowingPlaybackEngine()
        let repo = InMemoryEpisodeStateRepository()
        let controller = PlaybackController(engine: engine, stateRepository: repo)
        let identity = EpisodePlaybackIdentity(
            feedKey: try FeedKey.fromRawURLString("https://example.com/fail.xml"),
            episodeKey: EpisodeKey(rawValue: "fail-ep", source: .guid),
            title: "Fail",
            enclosureURL: URL(string: "https://cdn.example.com/fail.mp3")!,
            durationMs: 60_000
        )

        controller.play(identity)
        await controller.waitForPendingCommands()
        if case .failed = controller.status {
            // expected
        } else {
            Issue.record("Expected failed status, got \(controller.status)")
        }

        engine.shouldFailLoad = false
        engine.durationMs = 60_000
        controller.retry()
        await controller.waitForPendingCommands()
        #expect(controller.status == .playing)
    }

    @Test @MainActor func skipForwardWithoutDurationUsesDeltaCap() async throws {
        let previousSkip = PlaybackSettings.skipForwardSeconds()
        PlaybackSettings.setSkipForwardSeconds(30)
        defer { PlaybackSettings.setSkipForwardSeconds(previousSkip) }

        let engine = FakePlaybackEngine()
        engine.durationMs = nil
        let repo = InMemoryEpisodeStateRepository()
        let controller = PlaybackController(engine: engine, stateRepository: repo)
        let identity = EpisodePlaybackIdentity(
            feedKey: try FeedKey.fromRawURLString("https://example.com/nil-dur.xml"),
            episodeKey: EpisodeKey(rawValue: "nil-dur", source: .guid),
            title: "Nil Dur",
            enclosureURL: URL(string: "https://cdn.example.com/nil.mp3")!,
            durationMs: nil
        )
        controller.play(identity)
        await controller.waitForPendingCommands()
        engine.durationMs = nil
        // Clear any duration captured from engine callbacks during load.
        // skipForward uses controller.durationMs; when nil, cap = position + delta.
        engine.emitPosition(5_000, session: try #require(controller.sessionID))
        controller.skipForward()
        await controller.waitForPendingCommands()
        #expect(controller.positionMs == 35_000)
    }
}
