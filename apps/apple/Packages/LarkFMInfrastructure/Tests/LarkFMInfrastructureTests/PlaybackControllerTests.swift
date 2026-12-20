import Foundation
import Testing
import LarkFMCore
@testable import LarkFMInfrastructure

@MainActor
final class FakePlaybackEngine: PlaybackEngine {
    var boundSessionID: PlaybackSessionID?
    var onPositionMs: ((Int, PlaybackSessionID) -> Void)?
    var onStatus: ((PlaybackStatus, PlaybackSessionID) -> Void)?
    var onEnded: ((PlaybackSessionID) -> Void)?

    var positionMs: Int = 0
    var durationMs: Int? = 60_000
    private(set) var isPlaying = false
    private(set) var loadedURLs: [URL] = []
    var loadDelayNanoseconds: UInt64 = 0
    var loadError: (any Error)?
    var statusOnPlay: PlaybackStatus = .playing

    func load(url: URL, sessionID: PlaybackSessionID) async throws {
        if let loadError { throw loadError }
        boundSessionID = sessionID
        loadedURLs.append(url)
        positionMs = 0
        onStatus?(.loading, sessionID)
        if loadDelayNanoseconds > 0 {
            try await Task.sleep(nanoseconds: loadDelayNanoseconds)
        }
        onStatus?(.paused, sessionID)
    }

    func play() {
        isPlaying = true
        if let session = boundSessionID {
            onStatus?(statusOnPlay, session)
        }
    }

    func pause() {
        isPlaying = false
        if let session = boundSessionID {
            onStatus?(.paused, session)
        }
    }

    func seek(toMs positionMs: Int) async -> Bool {
        self.positionMs = max(0, positionMs)
        return true
    }

    func stop() {
        isPlaying = false
        boundSessionID = nil
    }

    private(set) var rate: Float = 1
    func setRate(_ rate: Float) { self.rate = rate }
    func currentRate() -> Float { rate }

    func currentPositionMs() -> Int { positionMs }
    func currentDurationMs() -> Int? { durationMs }

    func emitPosition(_ ms: Int, session: PlaybackSessionID) {
        positionMs = ms
        onPositionMs?(ms, session)
    }

    func emitEnded() {
        if let session = boundSessionID {
            onEnded?(session)
        }
    }
}

actor InMemoryEpisodeStateRepository: EpisodeStateRepository {
    private var states: [String: EpisodeStateSnapshot] = [:]

    func upsertProgress(_ snapshot: EpisodeStateSnapshot) async throws {
        states[snapshot.compositeKey] = snapshot
    }

    func fetchState(feedKey: FeedKey, episodeKey: EpisodeKey) async throws -> EpisodeStateSnapshot? {
        states["\(feedKey.rawValue)|\(episodeKey.rawValue)"]
    }

    func fetchMostRecentlyPlayed() async throws -> EpisodeStateSnapshot? {
        states.values.max(by: { $0.lastPlayedAt < $1.lastPlayedAt })
    }

    func listResumableStates(limit: Int, offset: Int) async throws -> [EpisodeStateSnapshot] {
        Array(states.values.filter { !$0.isCompleted && $0.positionMs > 0 }
            .sorted { $0.lastPlayedAt > $1.lastPlayedAt }
            .dropFirst(offset).prefix(limit))
    }

    func markCompleted(feedKey: FeedKey, episodeKey: EpisodeKey) async throws {
        let key = "\(feedKey.rawValue)|\(episodeKey.rawValue)"
        if let existing = states[key] {
            states[key] = EpisodeStateSnapshot(
                feedKey: feedKey,
                episodeKey: episodeKey,
                positionMs: existing.positionMs,
                durationMs: existing.durationMs,
                isCompleted: true,
                lastPlayedAt: Date(),
                title: existing.title,
                enclosureURL: existing.enclosureURL
            )
        } else {
            states[key] = EpisodeStateSnapshot(
                feedKey: feedKey,
                episodeKey: episodeKey,
                positionMs: 0,
                isCompleted: true
            )
        }
    }

    func markUnplayed(feedKey: FeedKey, episodeKey: EpisodeKey) async throws {
        let key = "\(feedKey.rawValue)|\(episodeKey.rawValue)"
        if let existing = states[key] {
            states[key] = EpisodeStateSnapshot(
                feedKey: feedKey,
                episodeKey: episodeKey,
                positionMs: 0,
                durationMs: existing.durationMs,
                isCompleted: false,
                lastPlayedAt: Date(),
                title: existing.title,
                enclosureURL: existing.enclosureURL
            )
        } else {
            states[key] = EpisodeStateSnapshot(
                feedKey: feedKey,
                episodeKey: episodeKey,
                positionMs: 0,
                isCompleted: false
            )
        }
    }
}

private func makeIdentity(
    key: String,
    title: String,
    url: String = "https://cdn.example.com/ep.mp3"
) throws -> EpisodePlaybackIdentity {
    EpisodePlaybackIdentity(
        feedKey: try FeedKey.fromRawURLString("https://example.com/show.xml"),
        episodeKey: EpisodeKey(rawValue: key, source: .guid),
        title: title,
        enclosureURL: URL(string: url)!,
        durationMs: 60_000
    )
}

@Test @MainActor
func playbackPausePersistsPosition() async throws {
    let engine = FakePlaybackEngine()
    let repo = InMemoryEpisodeStateRepository()
    let controller = PlaybackController(engine: engine, stateRepository: repo)
    let identity = try makeIdentity(key: "ep1", title: "One")

    controller.play(identity)
    await controller.waitForPendingCommands()
    engine.positionMs = 12_000
    controller.pause()
    await controller.waitForPendingCommands()

    struct Pause: Decodable {
        let persistedPositionMs: Int
        let statusAfterPause: String
    }
    let expected: Pause = try behaviorExpectation(
        "e1-pause-persist", events: ["play", "advance-to-12000ms", "pause"]
    )
    #expect(String(describing: controller.status) == expected.statusAfterPause)
    let saved = try await repo.fetchState(feedKey: identity.feedKey, episodeKey: identity.episodeKey)
    #expect(saved?.positionMs == expected.persistedPositionMs)
    #expect(saved?.title == "One")
}

@Test @MainActor
func playbackRestoreStartsPausedAtSavedPosition() async throws {
    let engine = FakePlaybackEngine()
    let configuration = try PersistenceStoreConfiguration.temporaryDisk()
    let identity = try makeIdentity(key: "ep-restore", title: "Restore Me")
    do {
        let repo = try PersistenceStore.open(configuration).makeEpisodeStateRepository()
        try await repo.upsertProgress(
            EpisodeStateSnapshot(
                feedKey: identity.feedKey,
                episodeKey: identity.episodeKey,
                positionMs: 45_000,
                durationMs: 60_000,
                lastPlayedAt: Date(),
                title: identity.title,
                enclosureURL: identity.enclosureURL.absoluteString
            )
        )
    }

    let reopened = try PersistenceStore.open(configuration).makeEpisodeStateRepository()
    let controller = PlaybackController(engine: engine, stateRepository: reopened)
    controller.restoreLastSessionPaused()
    await controller.waitForPendingCommands()

    struct Restore: Decodable {
        let positionMs: Int
        let status: String
        let autoplay: Bool
    }
    let expected: Restore = try behaviorExpectation(
        "e1-restore-paused", events: ["persist-position-45000ms", "close-store", "reopen", "restore"]
    )
    #expect(String(describing: controller.status) == expected.status)
    #expect(controller.positionMs == expected.positionMs)
    #expect(engine.isPlaying == expected.autoplay)
    #expect(controller.current?.episodeKey == identity.episodeKey)
}

@Test @MainActor
func playbackRestoreSkipsCompletedAndUsesLocalOnlyCandidate() async throws {
    let engine = FakePlaybackEngine()
    let repo = InMemoryEpisodeStateRepository()
    let inProgress = try makeIdentity(key: "unfinished", title: "Unfinished")
    let completed = try makeIdentity(key: "completed", title: "Completed")
    try await repo.upsertProgress(EpisodeStateSnapshot(
        feedKey: inProgress.feedKey, episodeKey: inProgress.episodeKey,
        positionMs: 14_000, lastPlayedAt: Date(timeIntervalSince1970: 100), title: inProgress.title
    ))
    try await repo.upsertProgress(EpisodeStateSnapshot(
        feedKey: completed.feedKey, episodeKey: completed.episodeKey,
        positionMs: 60_000, isCompleted: true, lastPlayedAt: Date(timeIntervalSince1970: 200),
        title: completed.title, enclosureURL: completed.enclosureURL.absoluteString
    ))
    let local = URL(fileURLWithPath: "/tmp/offline-fixture.audio")
    let controller = PlaybackController(engine: engine, stateRepository: repo)
    controller.attach(
        queue: InMemoryQueueRepository(), history: InMemoryHistoryRepository(),
        localFileURL: { _, key in key == inProgress.episodeKey ? local : nil }
    )
    controller.restoreLastSessionPaused()
    await controller.waitForPendingCommands()
    #expect(controller.current?.id == inProgress.id)
    #expect(engine.loadedURLs == [local])
    #expect(controller.positionMs == 14_000)
    #expect(controller.status == .paused)
}

@Test @MainActor
func playbackRestorePrefersVerifiedLocalFile() async throws {
    let engine = FakePlaybackEngine()
    let repo = InMemoryEpisodeStateRepository()
    let identity = try makeIdentity(key: "ep-local", title: "Local")
    try await repo.upsertProgress(
        EpisodeStateSnapshot(
            feedKey: identity.feedKey,
            episodeKey: identity.episodeKey,
            positionMs: 10_000,
            durationMs: 60_000,
            lastPlayedAt: Date(),
            title: identity.title,
            enclosureURL: identity.enclosureURL.absoluteString
        )
    )
    let localURL = URL(fileURLWithPath: "/tmp/larkfm-local-\(UUID().uuidString).audio")

    let controller = PlaybackController(engine: engine, stateRepository: repo)
    controller.attach(
        queue: InMemoryQueueRepository(),
        history: InMemoryHistoryRepository(),
        localFileURL: { feed, episode in
            feed == identity.feedKey && episode == identity.episodeKey ? localURL : nil
        }
    )
    controller.restoreLastSessionPaused()
    await controller.waitForPendingCommands()

    #expect(controller.current?.playbackURL == localURL)
    #expect(engine.loadedURLs.last == localURL)
}

@Test @MainActor
func playbackRestoreFallsBackToEnclosureWhenNoLocalFile() async throws {
    let engine = FakePlaybackEngine()
    let repo = InMemoryEpisodeStateRepository()
    let identity = try makeIdentity(key: "ep-no-local", title: "Remote")
    try await repo.upsertProgress(
        EpisodeStateSnapshot(
            feedKey: identity.feedKey,
            episodeKey: identity.episodeKey,
            positionMs: 10_000,
            durationMs: 60_000,
            lastPlayedAt: Date(),
            title: identity.title,
            enclosureURL: identity.enclosureURL.absoluteString
        )
    )

    let controller = PlaybackController(engine: engine, stateRepository: repo)
    controller.attach(
        queue: InMemoryQueueRepository(),
        history: InMemoryHistoryRepository(),
        localFileURL: { _, _ in nil }
    )
    controller.restoreLastSessionPaused()
    await controller.waitForPendingCommands()

    #expect(controller.current?.playbackURL == identity.enclosureURL)
    #expect(engine.loadedURLs.last == identity.enclosureURL)
}

@Test @MainActor
func staleSessionCallbacksAreIgnored() async throws {
    let engine = FakePlaybackEngine()
    let repo = InMemoryEpisodeStateRepository()
    let controller = PlaybackController(engine: engine, stateRepository: repo)
    let a = try makeIdentity(key: "a", title: "A", url: "https://cdn.example.com/a.mp3")
    let b = try makeIdentity(key: "b", title: "B", url: "https://cdn.example.com/b.mp3")

    controller.play(a)
    await controller.waitForPendingCommands()
    let sessionA = try #require(controller.sessionID)

    controller.play(b)
    await controller.waitForPendingCommands()
    let sessionB = try #require(controller.sessionID)
    #expect(sessionA != sessionB)

    engine.emitPosition(99_999, session: sessionA)
    #expect(controller.positionMs != 99_999)
    #expect(controller.current?.episodeKey == b.episodeKey)
}

@Test @MainActor
func switchingEpisodePersistsPreviousBeforeNewSession() async throws {
    let engine = FakePlaybackEngine()
    let repo = InMemoryEpisodeStateRepository()
    let controller = PlaybackController(engine: engine, stateRepository: repo)
    let a = try makeIdentity(key: "a", title: "A", url: "https://cdn.example.com/a.mp3")
    let b = try makeIdentity(key: "b", title: "B", url: "https://cdn.example.com/b.mp3")

    controller.play(a)
    await controller.waitForPendingCommands()
    engine.positionMs = 8_000
    controller.play(b)
    await controller.waitForPendingCommands()

    let savedA = try await repo.fetchState(feedKey: a.feedKey, episodeKey: a.episodeKey)
    #expect(savedA?.positionMs == 8_000)
    #expect(controller.current?.episodeKey == b.episodeKey)
}

@Test @MainActor
func persistForTerminationAwaitsFlushBeforeReturning() async throws {
    let engine = FakePlaybackEngine()
    let repo = InMemoryEpisodeStateRepository()
    let controller = PlaybackController(engine: engine, stateRepository: repo)
    let identity = try makeIdentity(key: "term", title: "Term")

    controller.play(identity)
    await controller.waitForPendingCommands()
    engine.positionMs = 9_000
    await controller.persistForTermination()

    #expect(controller.status == .paused)
    let saved = try await repo.fetchState(feedKey: identity.feedKey, episodeKey: identity.episodeKey)
    #expect(saved?.positionMs == 9_000)
}

@Test @MainActor
func queuedNaturalEndNotifiesQueueRemoval() async throws {
    let engine = FakePlaybackEngine()
    let repo = InMemoryEpisodeStateRepository()
    let queue = InMemoryQueueRepository()
    let history = InMemoryHistoryRepository()
    let controller = PlaybackController(engine: engine, stateRepository: repo)
    var removed: [(FeedKey, EpisodeKey)] = []
    controller.attach(
        queue: queue,
        history: history,
        onQueueItemRemoved: { feedKey, episodeKey in
            removed.append((feedKey, episodeKey))
        }
    )
    controller.continuousPlay = true

    let feed = try FeedKey.fromRawURLString("https://example.com/cont-tomb.xml")
    let a = EpisodePlaybackIdentity(
        feedKey: feed,
        episodeKey: EpisodeKey(rawValue: "a", source: .guid),
        title: "A",
        enclosureURL: URL(string: "https://cdn.example.com/a.mp3")!
    )
    let b = EpisodePlaybackIdentity(
        feedKey: feed,
        episodeKey: EpisodeKey(rawValue: "b", source: .guid),
        title: "B",
        enclosureURL: URL(string: "https://cdn.example.com/b.mp3")!
    )
    _ = try await queue.addToEnd(
        QueueEntrySnapshot(
            feedKey: b.feedKey,
            episodeKey: b.episodeKey,
            title: b.title,
            enclosureURL: b.enclosureURL.absoluteString,
            sortIndex: 0
        )
    )

    controller.play(a)
    await controller.waitForPendingCommands()
    engine.emitEnded()
    await controller.waitForPendingCommands()

    #expect(removed.isEmpty)
    #expect(controller.current?.episodeKey == b.episodeKey)
    engine.emitEnded()
    await controller.waitForPendingCommands()
    #expect(removed.count == 1)
    #expect(removed.first?.1 == b.episodeKey)
}

@Test @MainActor
func playbackRateAndSkipUsePlaybackSettings() async throws {
    PlaybackSettings.setSkipForwardSeconds(45)
    PlaybackSettings.setSkipBackSeconds(30)
    PlaybackSettings.setPreferredRate(1.0)
    defer {
        PlaybackSettings.setSkipForwardSeconds(30)
        PlaybackSettings.setSkipBackSeconds(15)
        PlaybackSettings.setPreferredRate(1.0)
    }

    let engine = FakePlaybackEngine()
    let repo = InMemoryEpisodeStateRepository()
    let controller = PlaybackController(engine: engine, stateRepository: repo)
    let identity = try makeIdentity(key: "rate", title: "Rate")
    controller.play(identity)
    await controller.waitForPendingCommands()

    controller.setRate(1.5)
    await controller.waitForPendingCommands()
    #expect(controller.rate == 1.5)
    #expect(engine.rate == 1.5)
    #expect(PlaybackSettings.preferredRate() == 1.5)

    engine.emitPosition(10_000, session: try #require(controller.sessionID))
    controller.skipForward()
    await controller.waitForPendingCommands()
    #expect(controller.positionMs == 55_000)

    engine.emitPosition(50_000, session: try #require(controller.sessionID))
    controller.skipBackward()
    await controller.waitForPendingCommands()
    #expect(controller.positionMs == 20_000)
}

@Test @MainActor
func resumeToggleMarkCompletedAndStopClear() async throws {
    let engine = FakePlaybackEngine()
    let repo = InMemoryEpisodeStateRepository()
    var completed: [EpisodeKey] = []
    let controller = PlaybackController(engine: engine, stateRepository: repo)
    controller.attach(
        queue: InMemoryQueueRepository(),
        history: InMemoryHistoryRepository(),
        onEpisodeCompleted: { completed.append($0.episodeKey) }
    )

    controller.resume()
    await controller.waitForPendingCommands()
    #expect(controller.status == .idle)

    let identity = try makeIdentity(key: "controls", title: "Controls")
    controller.play(identity)
    await controller.waitForPendingCommands()
    #expect(controller.status == .playing)

    controller.togglePlayPause()
    await controller.waitForPendingCommands()
    #expect(controller.status == .paused)
    #expect(engine.isPlaying == false)

    controller.togglePlayPause()
    await controller.waitForPendingCommands()
    #expect(controller.status == .playing)

    controller.markCompleted()
    await controller.waitForPendingCommands()
    #expect(completed.map(\.rawValue) == ["controls"])
    let marked = try await repo.fetchState(feedKey: identity.feedKey, episodeKey: identity.episodeKey)
    #expect(marked?.isCompleted == true)

    controller.markUnplayed()
    await controller.waitForPendingCommands()
    let reset = try await repo.fetchState(feedKey: identity.feedKey, episodeKey: identity.episodeKey)
    #expect(reset?.isCompleted == false)
    #expect(reset?.positionMs == 0)
    #expect(engine.positionMs == 0)
    #expect(controller.status == .playing)

    controller.stopAndClear()
    await controller.waitForPendingCommands()
    #expect(controller.current == nil)
    #expect(controller.status == .idle)
    #expect(controller.positionMs == 0)
}

@Test @MainActor
func togglePlayPauseRetriesAfterLoadFailure() async throws {
    let engine = FakePlaybackEngine()
    engine.loadError = PlaybackEngineError.loadFailed
    let controller = PlaybackController(engine: engine, stateRepository: InMemoryEpisodeStateRepository())
    let identity = try makeIdentity(key: "retry", title: "Retry")
    controller.play(identity)
    await controller.waitForPendingCommands()
    guard case .failed = controller.status else {
        Issue.record("expected failed status, got \(controller.status)")
        return
    }

    engine.loadError = nil
    controller.togglePlayPause()
    await controller.waitForPendingCommands()
    #expect(controller.status == .playing)
    #expect(engine.loadedURLs.count == 1)
}

@Test(arguments: [false, true]) @MainActor
func exhaustedQueueRespectsFallbackPreferenceAndSeekMarksCompletion(fallbackEnabled: Bool) async throws {
    let engine = FakePlaybackEngine()
    let repo = InMemoryEpisodeStateRepository()
    let suite = "larkfm.playback.tests.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let controller = PlaybackController(engine: engine, stateRepository: repo, playbackDefaults: defaults)
    if fallbackEnabled { controller.autoPlayUnplayed = true }
    let a = try makeIdentity(key: "a", title: "A", url: "https://cdn.example.com/a.mp3")
    let b = try makeIdentity(key: "b", title: "B", url: "https://cdn.example.com/b.mp3")
    controller.attach(
        queue: InMemoryQueueRepository(), history: InMemoryHistoryRepository(),
        nextUnplayed: { excluded in
            #expect(fallbackEnabled)
            #expect(excluded.contains(a.id))
            return excluded.contains(b.id) ? nil : b
        }
    )
    controller.play(a)
    await controller.waitForPendingCommands()
    controller.seek(toMs: 56_999)
    await controller.waitForPendingCommands()
    #expect(try await repo.fetchState(feedKey: a.feedKey, episodeKey: a.episodeKey)?.isCompleted == false)
    controller.seek(toMs: 57_000)
    await controller.waitForPendingCommands()
    #expect(try await repo.fetchState(feedKey: a.feedKey, episodeKey: a.episodeKey)?.isCompleted == true)
    engine.emitEnded()
    await controller.waitForPendingCommands()
    #expect(controller.current?.id == (fallbackEnabled ? b.id : a.id))
    #expect(controller.status == (fallbackEnabled ? .playing : .ended))
}


@Test @MainActor
func failedRestoreKeepsSavedProgressAcrossTerminationAndRetry() async throws {
    let engine = FakePlaybackEngine()
    engine.loadError = URLError(.notConnectedToInternet)
    let repo = InMemoryEpisodeStateRepository()
    let episode = try makeIdentity(key: "restore-offline", title: "Offline Restore")
    let saved = EpisodeStateSnapshot(
        feedKey: episode.feedKey, episodeKey: episode.episodeKey,
        positionMs: 180_000, durationMs: 600_000, title: episode.title,
        enclosureURL: episode.enclosureURL.absoluteString
    )
    engine.durationMs = saved.durationMs
    try await repo.upsertProgress(saved)
    let controller = PlaybackController(engine: engine, stateRepository: repo)
    controller.restoreLastSessionPaused()
    await controller.waitForPendingCommands()

    guard case .failed = controller.status else {
        Issue.record("Expected restore to fail with a disconnected network.")
        return
    }
    #expect(controller.positionMs == 180_000)
    await controller.persistForTermination()
    let afterTermination = try await repo.fetchState(feedKey: episode.feedKey, episodeKey: episode.episodeKey)
    #expect(afterTermination == saved)

    engine.loadError = nil
    controller.retry()
    await controller.waitForPendingCommands()
    #expect(controller.status == .playing)
    #expect(engine.positionMs == 180_000)
}

@Test @MainActor
func rapidSkipsAccumulateAndEndedEpisodeReloadsAfterMarkingUnplayed() async throws {
    let engine = FakePlaybackEngine()
    engine.durationMs = 600_000
    let suite = "larkfm.playback.tests.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let controller = PlaybackController(
        engine: engine, stateRepository: InMemoryEpisodeStateRepository(), playbackDefaults: defaults
    )
    controller.play(try makeIdentity(key: "skip-replay", title: "Skip and Replay"))
    await controller.waitForPendingCommands()

    controller.skipForward()
    controller.skipForward()
    controller.skipForward()
    await controller.waitForPendingCommands()
    #expect(controller.positionMs == 90_000)

    engine.emitEnded()
    await controller.waitForPendingCommands()
    #expect(engine.boundSessionID == nil)
    controller.markUnplayed()
    await controller.waitForPendingCommands()
    controller.togglePlayPause()
    await controller.waitForPendingCommands()
    #expect(controller.status == .playing)
    #expect(engine.loadedURLs.count == 2)
    #expect(engine.positionMs == 0)
}

@Test @MainActor
func bufferingRemainsPausableAndDoesNotReplaceListeningProgress() async throws {
    let engine = FakePlaybackEngine()
    engine.statusOnPlay = .buffering
    let repo = InMemoryEpisodeStateRepository()
    let controller = PlaybackController(engine: engine, stateRepository: repo)
    let episode = try makeIdentity(key: "buffering", title: "Buffering")
    controller.play(episode)
    await controller.waitForPendingCommands()
    #expect(controller.status == .buffering)
    #expect(try await repo.fetchState(feedKey: episode.feedKey, episodeKey: episode.episodeKey) == nil)

    controller.togglePlayPause()
    await controller.waitForPendingCommands()
    #expect(controller.status == .paused)
    #expect(engine.isPlaying == false)
}
