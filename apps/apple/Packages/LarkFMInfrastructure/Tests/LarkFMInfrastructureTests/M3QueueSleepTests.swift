import Foundation
import Testing
import LarkFMCore
@testable import LarkFMInfrastructure

@Test func queuePlayNextAndPersistAcrossReopen() async throws {
    let configuration = try PersistenceStoreConfiguration.temporaryDisk()
    let storeURL = try #require(configuration.storeURL)
    let first = try PersistenceStore.open(configuration)
    let queue = first.makeQueueRepository()
    let feed = try FeedKey.fromRawURLString("https://example.com/q.xml")
    let ep = EpisodeKey(rawValue: "ep1", source: .guid)
    let entry = QueueEntrySnapshot(
        feedKey: feed,
        episodeKey: ep,
        title: "One",
        enclosureURL: "https://cdn.example.com/1.mp3",
        sortIndex: 0
    )
    #expect(try await queue.addToEnd(entry) == .inserted)
    #expect(try await queue.addToEnd(entry) == .alreadyQueued)

    let reopened = try PersistenceStore.open(
        PersistenceStoreConfiguration(storeURL: storeURL, inMemory: false)
    )
    let listed = try await reopened.makeQueueRepository().listQueue()
    #expect(listed.count == 1)
    #expect(listed[0].title == "One")
}

@Test func queuePlayNextDequeuesAndReorders() async throws {
    let store = try PersistenceStore.open(PersistenceStoreConfiguration(inMemory: true))
    let queue = store.makeQueueRepository()
    let feed = try FeedKey.fromRawURLString("https://example.com/qn.xml")
    func entry(_ key: String) -> QueueEntrySnapshot {
        QueueEntrySnapshot(
            feedKey: feed,
            episodeKey: EpisodeKey(rawValue: key, source: .guid),
            title: key,
            enclosureURL: "https://cdn.example.com/\(key).mp3",
            sortIndex: 99
        )
    }

    #expect(try await queue.addToEnd(entry("a")) == .inserted)
    #expect(try await queue.playNext(entry("b")) == .inserted)
    #expect(try await queue.playNext(entry("b")) == .alreadyQueued)
    #expect(try await queue.playNext(entry("a")) == .movedToFront)
    #expect(try await queue.listQueue().map(\.title) == ["a", "b"])
    #expect(try await queue.playNext(entry("b")) == .movedToFront)
    #expect(try await queue.listQueue().map(\.title) == ["b", "a"])

    try await queue.move(fromOffsets: IndexSet(integer: 1), toOffset: 0)
    #expect(try await queue.listQueue().map(\.title) == ["a", "b"])

    #expect(try await queue.dequeueFront()?.title == "a")
    let remaining = try await queue.listQueue()
    #expect(remaining.map(\.title) == ["b"])
    #expect(remaining.first?.sortIndex == 0)
    #expect(try await queue.dequeueFront()?.title == "b")
    #expect(try await queue.dequeueFront() == nil)
}

@Test func favoritesAndHistoryClearKeepsProgress() async throws {
    let store = try PersistenceStore.open(PersistenceStoreConfiguration(inMemory: true))
    let feed = try FeedKey.fromRawURLString("https://example.com/h.xml")
    let ep = EpisodeKey(rawValue: "ep", source: .guid)
    let fav = store.makeFavoriteRepository()
    let hist = store.makeListeningHistoryRepository()
    let state = store.makeEpisodeStateRepository()

    try await fav.addFavorite(
        FavoriteSnapshot(feedKey: feed, episodeKey: ep, title: "T", enclosureURL: "https://x/a.mp3")
    )
    try await hist.upsertHistory(
        ListeningHistorySnapshot(feedKey: feed, episodeKey: ep, title: "T", enclosureURL: "https://x/a.mp3")
    )
    try await state.upsertProgress(
        EpisodeStateSnapshot(feedKey: feed, episodeKey: ep, positionMs: 900, title: "T")
    )

    try await hist.clearHistory()
    #expect(try await hist.listHistory(limit: 10).isEmpty)
    #expect(try await fav.listFavorites().count == 1)
    #expect(try await state.fetchState(feedKey: feed, episodeKey: ep)?.positionMs == 900)
}

@Test func markUnplayedResetsPosition() async throws {
    let store = try PersistenceStore.open(PersistenceStoreConfiguration(inMemory: true))
    let state = store.makeEpisodeStateRepository()
    let feed = try FeedKey.fromRawURLString("https://example.com/m.xml")
    let ep = EpisodeKey(rawValue: "ep", source: .guid)
    try await state.upsertProgress(
        EpisodeStateSnapshot(
            feedKey: feed,
            episodeKey: ep,
            positionMs: 5000,
            isCompleted: true,
            title: "T"
        )
    )
    try await state.markUnplayed(feedKey: feed, episodeKey: ep)
    let loaded = try await state.fetchState(feedKey: feed, episodeKey: ep)
    #expect(loaded?.positionMs == 0)
    #expect(loaded?.isCompleted == false)
}

@Test @MainActor
func sleepTimerBlocksContinuousPlayOnEnd() async throws {
    let engine = FakePlaybackEngine()
    let repo = InMemoryEpisodeStateRepository()
    let queue = InMemoryQueueRepository()
    let history = InMemoryHistoryRepository()
    let controller = PlaybackController(engine: engine, stateRepository: repo)
    controller.attach(queue: queue, history: history)
    controller.continuousPlay = true
    controller.sleepTimer.setMode(.endOfEpisode)

    let feed = try FeedKey.fromRawURLString("https://example.com/s.xml")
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
    struct Sleep: Decodable {
        let currentEpisode: String
        let queueCount: Int
        let status: String
    }
    let expected: Sleep = try behaviorExpectation(
        "m3-sleep-blocks-next", events: ["play-a", "queue-b", "sleep-end-of-episode", "natural-end"]
    )
    #expect(controller.current?.episodeKey.rawValue == expected.currentEpisode)
    #expect(try await queue.listQueue().count == expected.queueCount)
    #expect(expected.status == "ended-or-paused")
    #expect(controller.status == .ended || controller.status == .paused)
}

@Test @MainActor
func sleepTimerMinutesModeFiresAndCancelClearsState() async throws {
    let timer = SleepTimer()
    var fired = false
    timer.configure { fired = true }
    // Wait for the poll to fire, allowing for MainActor contention during parallel tests.
    timer.setMode(.minutes(1), referenceNow: Date().addingTimeInterval(-120))
    let clock = ContinuousClock()
    let deadline = clock.now.advanced(by: .seconds(3))
    while !fired && clock.now < deadline {
        try await clock.sleep(for: .milliseconds(20))
    }
    #expect(fired)
    #expect(timer.firedBlockingNext)
    #expect(timer.state.mode == .off)

    fired = false
    timer.setMode(.minutes(5), referenceNow: Date())
    timer.cancel(keepPlayback: true)
    #expect(timer.state.mode == .off)
    #expect(timer.firedBlockingNext == false)
    try await Task.sleep(nanoseconds: 600_000_000)
    #expect(fired == false)
}

@Test @MainActor
func continuousPlayKeepsNextItemQueuedUntilItFinishes() async throws {
    let engine = FakePlaybackEngine()
    let repo = InMemoryEpisodeStateRepository()
    let queue = InMemoryQueueRepository()
    let history = InMemoryHistoryRepository()
    let controller = PlaybackController(engine: engine, stateRepository: repo)
    controller.attach(queue: queue, history: history)
    controller.continuousPlay = true
    controller.sleepTimer.setMode(.off)

    let feed = try FeedKey.fromRawURLString("https://example.com/c.xml")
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
    struct Continuous: Decodable {
        let currentEpisode: String
        let queueEmpty: Bool
    }
    let expected: Continuous = try behaviorExpectation(
        "m3-queue-continuous", events: ["play-a", "queue-b", "natural-end", "continuous-on", "sleep-off"]
    )
    #expect(controller.current?.episodeKey.rawValue == expected.currentEpisode)
    #expect(try await queue.listQueue().isEmpty == expected.queueEmpty)
    #expect(try await queue.listQueue().map(\.episodeKey) == [b.episodeKey])
    engine.emitEnded()
    await controller.waitForPendingCommands()
    #expect(try await queue.listQueue().isEmpty)
}

@Test @MainActor
func sleepTimerRestoresActiveModeAndDiscardsExpiredDeadline() throws {
    let suite = "larkfm.sleep.test." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let now = Date()
    SleepTimer(defaults: defaults).setMode(.minutes(5), referenceNow: now)
    let timer = SleepTimer(defaults: defaults)
    timer.restore(now: now.addingTimeInterval(10))
    #expect(timer.state.mode == .minutes(5))
    #expect(timer.state.firesAt == now.addingTimeInterval(300))
    timer.restore(now: now.addingTimeInterval(400))
    #expect(timer.state == .inactive)
    timer.setMode(.endOfEpisode)
    let restored = SleepTimer(defaults: defaults)
    restored.restore(now: now)
    #expect(restored.state.mode == .endOfEpisode)
    #expect(restored.handleEpisodeEnded())
}

actor InMemoryQueueRepository: QueueRepository {
    private var items: [QueueEntrySnapshot] = []

    func listQueue() async throws -> [QueueEntrySnapshot] { items }
    func playNext(_ entry: QueueEntrySnapshot) async throws -> QueueInsertResult {
        if items.contains(where: { $0.compositeKey == entry.compositeKey }) { return .alreadyQueued }
        items.insert(entry, at: 0)
        return .inserted
    }
    func addToEnd(_ entry: QueueEntrySnapshot) async throws -> QueueInsertResult {
        if items.contains(where: { $0.compositeKey == entry.compositeKey }) { return .alreadyQueued }
        items.append(entry)
        return .inserted
    }
    func remove(feedKey: FeedKey, episodeKey: EpisodeKey) async throws {
        items.removeAll { $0.feedKey == feedKey && $0.episodeKey == episodeKey }
    }
    func move(fromOffsets: IndexSet, toOffset: Int) async throws {
        items = QueueStore.reordered(items, fromOffsets: fromOffsets, toOffset: toOffset)
    }
    func dequeueFront() async throws -> QueueEntrySnapshot? {
        guard !items.isEmpty else { return nil }
        return items.removeFirst()
    }
    func removeAll(forFeedKey feedKey: FeedKey) async throws {
        items.removeAll { $0.feedKey == feedKey }
    }
}

actor InMemoryHistoryRepository: ListeningHistoryRepository {
    private var items: [ListeningHistorySnapshot] = []
    func listHistory(limit: Int) async throws -> [ListeningHistorySnapshot] {
        Array(items.prefix(limit))
    }
    func upsertHistory(_ item: ListeningHistorySnapshot) async throws {
        items.removeAll { $0.compositeKey == item.compositeKey }
        items.insert(item, at: 0)
    }
    func clearHistory() async throws { items = [] }
    func removeAll(forFeedKey feedKey: FeedKey) async throws {
        items.removeAll { $0.feedKey == feedKey }
    }
}


@Test func playedHistoryFiltersBeforePagingPastRecentIncompleteEntries() async throws {
    let store = try PersistenceStore.open(PersistenceStoreConfiguration(inMemory: true))
    let history = store.makeListeningHistoryRepository()
    let state = store.makeEpisodeStateRepository()
    let feed = FeedKey(rawValue: "history-feed")
    for index in 0..<170 {
        let key = EpisodeKey(rawValue: "episode-\(index)", source: .guid)
        let date = Date(timeIntervalSince1970: Double(index))
        try await history.upsertHistory(ListeningHistorySnapshot(
            feedKey: feed, episodeKey: key, title: "Episode \(index)", lastListenedAt: date
        ))
        if index < 60 {
            try await state.upsertProgress(EpisodeStateSnapshot(
                feedKey: feed, episodeKey: key, positionMs: 1_000, isCompleted: true, lastPlayedAt: date
            ))
        }
    }

    let played = try await history.historyPage(playedOnly: true, limit: 50, offset: 0)
    #expect(played.items.count == 50)
    #expect(played.items.first?.title == "Episode 59")
    let next = try #require(played.nextOffset)
    let older = try await history.historyPage(playedOnly: true, limit: 50, offset: next)
    #expect(older.items.count == 10)
    #expect(older.items.last?.title == "Episode 0")
    #expect(older.nextOffset == nil)
    #expect(Set(played.items.map(\.id)).isDisjoint(with: older.items.map(\.id)))
    let all = try await history.historyPage(playedOnly: false, limit: 50, offset: 0)
    #expect(all.items.first?.title == "Episode 169")
}
