import Foundation
import Testing
import LarkFMCore
@testable import LarkFMInfrastructure

actor ScriptedFeedFetcher: FeedFetching {
    struct Response: Sendable {
        let data: Data
        let finalURL: URL
        let error: (any Error)?
    }

    private var queue: [String: [Response]] = [:]
    private(set) var fetchCountByURL: [String: Int] = [:]

    func enqueue(url: URL, data: Data, finalURL: URL? = nil) {
        queue[url.absoluteString, default: []].append(
            Response(data: data, finalURL: finalURL ?? url, error: nil)
        )
    }

    func enqueueFailure(url: URL, error: any Error) {
        queue[url.absoluteString, default: []].append(
            Response(data: Data(), finalURL: url, error: error)
        )
    }

    func fetchCount(for url: URL) -> Int {
        fetchCountByURL[url.absoluteString] ?? 0
    }

    nonisolated func fetchData(from url: URL) async throws -> (Data, URL) {
        try await self._fetch(url)
    }

    private func _fetch(_ url: URL) async throws -> (Data, URL) {
        fetchCountByURL[url.absoluteString, default: 0] += 1
        guard var bucket = queue[url.absoluteString], !bucket.isEmpty else {
            throw FeedFetchError.invalidResponse
        }
        let next = bucket.removeFirst()
        queue[url.absoluteString] = bucket
        if let error = next.error {
            throw error
        }
        return (next.data, next.finalURL)
    }
}

private func repositoryRoot(filePath: String = #filePath) throws -> URL {
    var url = URL(fileURLWithPath: filePath)
    for _ in 0..<12 {
        url.deleteLastPathComponent()
        let marker = url.appendingPathComponent("packages/contracts/feeds/native-v1/SPEC.md")
        if FileManager.default.fileExists(atPath: marker.path) {
            return url
        }
    }
    throw PersistenceError.notFound
}

private func fixtureData(_ relative: String) throws -> Data {
    let url = try repositoryRoot().appendingPathComponent(relative)
    return try Data(contentsOf: url)
}

@Test func cancelKeepsEpisodesAndResubscribeReusesKey() async throws {
    let store = try PersistenceStore.open(PersistenceStoreConfiguration(inMemory: true))
    let repo = store.makeSubscriptionRepository()
    let data = try fixtureData("packages/contracts/feeds/native-v1/fixtures/feed-basic-rss20/input.xml")
    let parsed = try RSSFeedParser.parse(data: data)
    let feedURL = URL(string: "https://example.com/basic.xml")!
    let subscribed = try await repo.confirmSubscribe(feedURL: feedURL, parsed: parsed)
    let feedKey = subscribed.feedKey

    let stateRepo = store.makeEpisodeStateRepository()
    let firstEpisode = try await repo.listEpisodes(feedKey: feedKey, limit: 1, offset: 0).first!
    try await stateRepo.upsertProgress(
        EpisodeStateSnapshot(
            feedKey: feedKey,
            episodeKey: firstEpisode.episodeKey,
            positionMs: 1500,
            title: firstEpisode.title,
            enclosureURL: firstEpisode.enclosureURL
        )
    )

    _ = try await repo.cancelSubscription(feedKey: feedKey)
    let afterCancel = try await repo.fetchSubscription(feedKey: feedKey)
    #expect(afterCancel?.status == .cancelled)
    let episodes = try await repo.listEpisodes(feedKey: feedKey, limit: 10, offset: 0)
    #expect(episodes.count == 2)
    let state = try await stateRepo.fetchState(feedKey: feedKey, episodeKey: firstEpisode.episodeKey)
    #expect(state?.positionMs == 1500)

    let activeOnly = try await repo.listSubscriptions(includingCancelled: false)
    #expect(activeOnly.isEmpty)

    let again = try await repo.resubscribe(feedKey: feedKey)
    #expect(again.feedKey == feedKey)
    #expect(again.status == .active)
}

@Test @MainActor func deletePodcastCommitsLibraryAndTombstonesTogether() async throws {
    let store = try PersistenceStore.open(PersistenceStoreConfiguration(inMemory: true))
    let repo = store.makeSubscriptionRepository()
    let data = try fixtureData("packages/contracts/feeds/native-v1/fixtures/feed-basic-rss20/input.xml")
    let feedURL = URL(string: "https://example.com/delete-me.xml")!
    let subscribed = try await repo.confirmSubscribe(feedURL: feedURL, parsed: RSSFeedParser.parse(data: data))
    let feedKey = subscribed.feedKey
    let episode = try #require(await repo.listEpisodes(feedKey: feedKey, limit: 1, offset: 0).first)
    let episodeKey = episode.episodeKey
    let queue = store.makeQueueRepository()
    let favorites = store.makeFavoriteRepository()
    let history = store.makeListeningHistoryRepository()
    let states = store.makeEpisodeStateRepository()
    let downloads = store.makeDownloadRepository()
    let sync = store.makeSyncStore()
    _ = try await queue.addToEnd(QueueEntrySnapshot(feedKey: feedKey, episodeKey: episodeKey, title: episode.title, sortIndex: 0))
    try await favorites.addFavorite(FavoriteSnapshot(feedKey: feedKey, episodeKey: episodeKey, title: episode.title))
    try await history.upsertHistory(ListeningHistorySnapshot(feedKey: feedKey, episodeKey: episodeKey, title: episode.title))
    try await states.upsertProgress(EpisodeStateSnapshot(feedKey: feedKey, episodeKey: episodeKey, positionMs: 42))
    try await downloads.upsertAsset(DownloadAssetSnapshot(
        feedKey: feedKey, episodeKey: episodeKey, title: episode.title,
        enclosureURL: "https://example.test/one.mp3", relativePath: "one.audio", isValid: true
    ))
    try await sync.upsertPodcastMap(CloudPodcastMap(feedKey: feedKey, cloudPodcastID: "podcast-id", feedURL: feedURL.absoluteString))
    try await sync.upsertEpisodeMap(CloudEpisodeMap(
        feedKey: feedKey, episodeKey: episodeKey, cloudEpisodeID: "episode-id", cloudPodcastID: "podcast-id"
    ))

    let cancelled = Task { await repo.deletePodcast(feedKey: feedKey, syncUserID: "user") }
    cancelled.cancel()
    #expect(!(await cancelled.value.result.isComplete))
    #expect(try await repo.fetchSubscription(feedKey: feedKey) != nil)
    #expect(try await queue.listQueue().count == 1)
    #expect(try await favorites.listFavorites().count == 1)
    #expect(try await history.listHistory(limit: 5).count == 1)
    #expect(try await downloads.listAssets().count == 1)
    #expect(try await sync.pendingTombstones(kind: .subscription, userID: "user").isEmpty)

    let deletion = await repo.deletePodcast(feedKey: feedKey, syncUserID: "user")
    #expect(deletion.result.isComplete)
    #expect(deletion.result.removedEpisodes == 2)
    #expect(deletion.result.removedStates == 1)
    #expect(deletion.files == ["one.audio"])
    #expect(try await repo.fetchSubscription(feedKey: feedKey) == nil)
    #expect(try await repo.listEpisodes(feedKey: feedKey, limit: 10, offset: 0).isEmpty)
    #expect(try await queue.listQueue().isEmpty)
    #expect(try await favorites.listFavorites().isEmpty)
    #expect(try await history.listHistory(limit: 5).isEmpty)
    #expect(try await downloads.listAssets().isEmpty)
    #expect(try await sync.pendingTombstones(kind: .subscription, userID: "user") == ["podcast-id"])
    #expect(try await sync.pendingTombstones(kind: .queue, userID: "user") == ["episode-id"])
    #expect(try await sync.pendingTombstones(kind: .favorite, userID: "user") == ["episode-id"])
}

@Test func refreshDoesNotReviveCancelled() async throws {
    let store = try PersistenceStore.open(PersistenceStoreConfiguration(inMemory: true))
    let repo = store.makeSubscriptionRepository()
    let data = try fixtureData("packages/contracts/feeds/native-v1/fixtures/feed-basic-rss20/input.xml")
    let parsed = try RSSFeedParser.parse(data: data)
    let feedURL = URL(string: "https://example.com/cancelled-refresh.xml")!
    let subscribed = try await repo.confirmSubscribe(feedURL: feedURL, parsed: parsed)
    _ = try await repo.cancelSubscription(feedKey: subscribed.feedKey)
    await #expect(throws: CancellationError.self) {
        try await repo.applyRefresh(feedKey: subscribed.feedKey, parsed: parsed, finalURL: nil)
    }
    let after = try await repo.fetchSubscription(feedKey: subscribed.feedKey)
    #expect(after?.status == .cancelled)
    #expect(after?.lastRefreshedAt == nil)
}

@Test @MainActor
func refreshMergeAndPartialFailure() async throws {
    let store = try PersistenceStore.open(PersistenceStoreConfiguration(inMemory: true))
    let repo = store.makeSubscriptionRepository()
    let basic = try fixtureData("packages/contracts/feeds/native-v1/fixtures/feed-basic-rss20/input.xml")
    let itunes = try fixtureData("packages/contracts/feeds/native-v1/fixtures/feed-itunes-dc-ns/input.xml")

    let urlA = URL(string: "https://example.com/a.xml")!
    let urlB = URL(string: "https://example.com/b.xml")!
    let subA = try await repo.confirmSubscribe(
        feedURL: urlA,
        parsed: try RSSFeedParser.parse(data: basic)
    )
    let subB = try await repo.confirmSubscribe(
        feedURL: urlB,
        parsed: try RSSFeedParser.parse(data: itunes)
    )

    let fetcher = ScriptedFeedFetcher()
    await fetcher.enqueue(url: urlA, data: basic)
    await fetcher.enqueueFailure(url: urlB, error: FeedFetchError.httpStatus(500))

    let coordinator = FeedRefreshCoordinator(
        fetcher: fetcher,
        repository: repo,
        interval: .off,
        maxConcurrent: 2
    )

    async let first = coordinator.refresh(feedKey: subA.feedKey).value
    async let second = coordinator.refresh(feedKey: subA.feedKey).value
    let outcomes = await [first, second]
    #expect(await fetcher.fetchCount(for: urlA) == 1)
    #expect(outcomes.allSatisfy {
        if case .succeeded = $0.phase { return true }
        return false
    })

    let failed = await coordinator.refresh(feedKey: subB.feedKey).value
    if case .failed = failed.phase {
        // expected
    } else {
        Issue.record("Expected feed B failure")
    }
    let episodesB = try await repo.listEpisodes(feedKey: subB.feedKey, limit: 20, offset: 0)
    #expect(!episodesB.isEmpty)
    let snapB = try await repo.fetchSubscription(feedKey: subB.feedKey)
    #expect(snapB?.lastRefreshError != nil)
}

@Test func redirectWritesAliasAndResolves() async throws {
    let store = try PersistenceStore.open(PersistenceStoreConfiguration(inMemory: true))
    let repo = store.makeSubscriptionRepository()
    struct Input: Decodable {
        let initialURL: URL
        let finalURL: URL
        let rssFixture: String
    }
    struct Expected: Decodable {
        let feedKey: String
        let canonicalURL: URL
    }
    let fixtures = "packages/contracts/feeds/native-v1/fixtures"
    let input = try JSONDecoder().decode(Input.self, from: fixtureData("\(fixtures)/redirect-alias/input.json"))
    let expected = try JSONDecoder().decode(Expected.self, from: fixtureData("\(fixtures)/redirect-alias/expected.json"))
    let parsed = try RSSFeedParser.parse(data: fixtureData("\(fixtures)/\(input.rssFixture)"))
    let subscribed = try await repo.confirmSubscribe(feedURL: input.initialURL, parsed: parsed)
    let refreshed = try await repo.applyRefresh(feedKey: subscribed.feedKey, parsed: parsed, finalURL: input.finalURL)
    #expect(refreshed.subscription.feed?.canonicalURL == expected.canonicalURL)
    #expect(try await repo.resolveFeedKey(for: input.initialURL).rawValue == expected.feedKey)
    #expect(try await repo.resolveFeedKey(for: input.finalURL).rawValue == expected.feedKey)
}

@Test func guidUpgradeMigratesSingleEpisode() async throws {
    let store = try PersistenceStore.open(PersistenceStoreConfiguration(inMemory: true))
    let repo = store.makeSubscriptionRepository()
    let before = try fixtureData(
        "packages/contracts/feeds/native-v1/fixtures/guid-upgrade-before/input.xml"
    )
    let after = try fixtureData(
        "packages/contracts/feeds/native-v1/fixtures/guid-upgrade-after/input.xml"
    )
    let feedURL = URL(string: "https://example.com/upgrade.xml")!
    let subscribed = try await repo.confirmSubscribe(
        feedURL: feedURL,
        parsed: try RSSFeedParser.parse(data: before)
    )
    let beforeEpisodes = try await repo.listEpisodes(feedKey: subscribed.feedKey, limit: 10, offset: 0)
    #expect(beforeEpisodes.count == 1)
    #expect(beforeEpisodes[0].episodeKey.source == .link)

    let stateRepo = store.makeEpisodeStateRepository()
    try await stateRepo.upsertProgress(
        EpisodeStateSnapshot(
            feedKey: subscribed.feedKey,
            episodeKey: beforeEpisodes[0].episodeKey,
            positionMs: 4200,
            title: beforeEpisodes[0].title,
            enclosureURL: beforeEpisodes[0].enclosureURL
        )
    )

    let oldEpisode = beforeEpisodes[0]
    let queue = store.makeQueueRepository()
    let favorites = store.makeFavoriteRepository()
    let history = store.makeListeningHistoryRepository()
    let downloads = store.makeDownloadRepository()
    let sync = store.makeSyncStore()
    try await queue.addToEnd(
        QueueEntrySnapshot(
            feedKey: oldEpisode.feedKey,
            episodeKey: oldEpisode.episodeKey,
            title: oldEpisode.title,
            enclosureURL: oldEpisode.enclosureURL,
            sortIndex: 0
        )
    )
    try await favorites.addFavorite(
        FavoriteSnapshot(
            feedKey: oldEpisode.feedKey,
            episodeKey: oldEpisode.episodeKey,
            title: oldEpisode.title,
            enclosureURL: oldEpisode.enclosureURL
        )
    )
    try await history.upsertHistory(
        ListeningHistorySnapshot(
            feedKey: oldEpisode.feedKey,
            episodeKey: oldEpisode.episodeKey,
            title: oldEpisode.title,
            enclosureURL: oldEpisode.enclosureURL
        )
    )
    try await downloads.upsertAsset(
        DownloadAssetSnapshot(
            feedKey: oldEpisode.feedKey,
            episodeKey: oldEpisode.episodeKey,
            title: oldEpisode.title,
            enclosureURL: oldEpisode.enclosureURL ?? "https://cdn.example.com/old.mp3",
            relativePath: "kept.audio",
            byteSize: 4,
            isValid: true
        )
    )
    try await sync.upsertEpisodeMap(
        CloudEpisodeMap(
            feedKey: oldEpisode.feedKey,
            episodeKey: oldEpisode.episodeKey,
            cloudEpisodeID: "cloud-ep",
            cloudPodcastID: "cloud-pod"
        )
    )

    _ = try await repo.applyRefresh(
        feedKey: subscribed.feedKey,
        parsed: try RSSFeedParser.parse(data: after),
        finalURL: nil
    )
    let afterEpisodes = try await repo.listEpisodes(feedKey: subscribed.feedKey, limit: 10, offset: 0)
    #expect(afterEpisodes.count == 1)
    #expect(afterEpisodes[0].episodeKey.source == .guid)
    let migrated = try await stateRepo.fetchState(
        feedKey: subscribed.feedKey,
        episodeKey: afterEpisodes[0].episodeKey
    )
    #expect(migrated?.positionMs == 4200)

    let newKey = afterEpisodes[0].episodeKey
    #expect(try await queue.listQueue().map(\.episodeKey) == [newKey])
    #expect(try await favorites.isFavorite(feedKey: subscribed.feedKey, episodeKey: newKey))
    #expect(try await history.listHistory(limit: 5).map(\.episodeKey) == [newKey])
    let asset = try await downloads.fetchAsset(feedKey: subscribed.feedKey, episodeKey: newKey)
    #expect(asset?.relativePath == "kept.audio")
    #expect(asset?.isValid == true)
    let map = try await sync.fetchEpisodeMap(compositeKey: "\(subscribed.feedKey.rawValue)|\(newKey.rawValue)")
    #expect(map?.cloudEpisodeID == "cloud-ep")
}

@Test func unchangedRefreshDoesNotBumpContentTimestamp() async throws {
    let store = try PersistenceStore.open(PersistenceStoreConfiguration(inMemory: true))
    let repo = store.makeSubscriptionRepository()
    let xml = """
    <?xml version="1.0"?>
    <rss version="2.0"><channel><title>Steady Show</title>
    <item><title>Steady Episode</title><guid>steady-1</guid>
    <enclosure url="https://cdn.example.com/steady.mp3" length="1" type="audio/mpeg"/>
    <pubDate>Thu, 02 May 2024 10:00:00 GMT</pubDate></item></channel></rss>
    """
    let parsed = try RSSFeedParser.parse(data: Data(xml.utf8))
    let subscribed = try await repo.confirmSubscribe(
        feedURL: URL(string: "https://example.com/steady.xml")!,
        parsed: parsed
    )
    let before = try await repo.listEpisodes(feedKey: subscribed.feedKey, limit: 5, offset: 0)
    #expect(before[0].contentUpdatedAt == nil)
    _ = try await repo.applyRefresh(feedKey: subscribed.feedKey, parsed: parsed, finalURL: nil)
    let after = try await repo.listEpisodes(feedKey: subscribed.feedKey, limit: 5, offset: 0)
    #expect(after[0].contentUpdatedAt == nil)
}

@Test func signedEnclosureUpdatesInPlace() async throws {
    let store = try PersistenceStore.open(PersistenceStoreConfiguration(inMemory: true))
    let repo = store.makeSubscriptionRepository()
    let feedURL = URL(string: "https://example.com/signed.xml")!
    let firstXML = """
    <?xml version="1.0"?>
    <rss version="2.0"><channel><title>Signed Show</title>
    <item><title>Signed Episode</title><guid>signed-guid-1</guid>
    <enclosure url="https://cdn.example.com/signed/ep1.mp3?token=old" length="1" type="audio/mpeg"/>
    <pubDate>Thu, 02 May 2024 10:00:00 GMT</pubDate></item></channel></rss>
    """
    let second = try fixtureData(
        "packages/contracts/feeds/native-v1/fixtures/signed-enclosure-change/input.xml"
    )
    let subscribed = try await repo.confirmSubscribe(
        feedURL: feedURL,
        parsed: try RSSFeedParser.parse(data: Data(firstXML.utf8))
    )
    _ = try await repo.applyRefresh(
        feedKey: subscribed.feedKey,
        parsed: try RSSFeedParser.parse(data: second),
        finalURL: nil
    )
    let episodes = try await repo.listEpisodes(feedKey: subscribed.feedKey, limit: 5, offset: 0)
    #expect(episodes.count == 1)
    #expect(episodes[0].enclosureURL?.contains("token=new-token") == true)
}

@Test func ambiguousGUIDUpgradeDoesNotMerge() async throws {
    let store = try PersistenceStore.open(PersistenceStoreConfiguration(inMemory: true))
    let repo = store.makeSubscriptionRepository()
    // Two non-GUID rows share title+pubDate so a later GUID item matches both → no merge.
    let seedXML = """
    <?xml version="1.0"?>
    <rss version="2.0"><channel><title>Ambiguous Show</title>
    <item><title>Twin A</title><link>https://example.com/ambiguous/a</link>
    <pubDate>Fri, 03 May 2024 10:00:00 GMT</pubDate>
    <enclosure url="https://cdn.example.com/ambiguous/a.mp3" length="1" type="audio/mpeg"/></item>
    <item><title>Twin A</title><link>https://example.com/ambiguous/b</link>
    <pubDate>Fri, 03 May 2024 10:00:00 GMT</pubDate>
    <enclosure url="https://cdn.example.com/ambiguous/b.mp3" length="1" type="audio/mpeg"/></item>
    </channel></rss>
    """
    let feedURL = URL(string: "https://example.com/ambiguous.xml")!
    let subscribed = try await repo.confirmSubscribe(
        feedURL: feedURL,
        parsed: try RSSFeedParser.parse(data: Data(seedXML.utf8))
    )
    let beforeCount = try await repo.listEpisodes(feedKey: subscribed.feedKey, limit: 10, offset: 0).count
    #expect(beforeCount == 2)

    let after = try fixtureData(
        "packages/contracts/feeds/native-v1/fixtures/duplicate-guid-ambiguous/input.xml"
    )
    _ = try await repo.applyRefresh(
        feedKey: subscribed.feedKey,
        parsed: try RSSFeedParser.parse(data: after),
        finalURL: nil
    )
    let afterCount = try await repo.listEpisodes(feedKey: subscribed.feedKey, limit: 10, offset: 0).count
    #expect(afterCount == 3)
}

@Test func largeFeedParseAndWrite() async throws {
    struct Expected: Decodable {
        let episodeCount: Int
        let skippedCount: Int
        let episodeKeys: [String]
    }
    let fixture = "packages/contracts/feeds/native-v1/fixtures/feed-large-items"
    let expected = try JSONDecoder().decode(Expected.self, from: fixtureData("\(fixture)/expected.json"))
    let parsed = try RSSFeedParser.parse(data: fixtureData("\(fixture)/input.xml"))
    #expect(parsed.episodes.count == expected.episodeCount)
    #expect(parsed.skippedCount == expected.skippedCount)
    #expect(parsed.episodes.map(\.episodeKey.rawValue) == expected.episodeKeys)

    let store = try PersistenceStore.open(PersistenceStoreConfiguration(inMemory: true))
    let repo = store.makeSubscriptionRepository()
    let url = URL(string: "https://example.com/large.xml")!
    _ = try await repo.confirmSubscribe(feedURL: url, parsed: parsed)
    let page = try await repo.listEpisodes(
        feedKey: try await repo.resolveFeedKey(for: url),
        limit: 50,
        offset: 0
    )
    #expect(page.count == 50)
}

@Test func syntheticLibrarySmallBaselineRuns() async throws {
    let metrics = try await SyntheticLibrarySeeder.measureSmallBaseline(
        feedCount: 10,
        episodesPerFeed: 100
    )
    #expect(metrics.feedCount == 10)
    #expect(metrics.episodesPerFeed == 100)
    #expect(metrics.seedSeconds >= 0)
    print(
        "[M4 baseline] feeds=\(metrics.feedCount) eps/feed=\(metrics.episodesPerFeed) "
            + "openMs=\(String(format: "%.1f", metrics.openStoreMs)) "
            + "seedSec=\(String(format: "%.2f", metrics.seedSeconds)) "
            + "listMs=\(String(format: "%.1f", metrics.listSubscriptionsMs)) "
            + "pageMs=\(String(format: "%.1f", metrics.firstPageEpisodesMs)) "
            + "searchMs=\(String(format: "%.1f", metrics.searchTitlesMs))"
    )
}


@Test @MainActor
func scheduledRefreshSkipsRestrictedPathsWithoutBlockingManualRefresh() async throws {
    let store = try PersistenceStore.open(PersistenceStoreConfiguration(inMemory: true))
    let repository = store.makeSubscriptionRepository()
    let url = try #require(URL(string: "https://example.test/network.rss"))
    let data = try fixtureData("packages/contracts/feeds/native-v1/fixtures/feed-basic-rss20/input.xml")
    _ = try await repository.confirmSubscribe(feedURL: url, parsed: RSSFeedParser.parse(data: data))
    let fetcher = ScriptedFeedFetcher()
    await fetcher.enqueue(url: url, data: data)
    await fetcher.enqueue(url: url, data: data)

    let coordinator = FeedRefreshCoordinator(
        fetcher: fetcher, repository: repository, interval: .minutes30,
        pauseOnRestrictedNetwork: true
    )
    for path in [
        RefreshNetworkPath(available: false),
        RefreshNetworkPath(available: true, expensive: true),
        RefreshNetworkPath(available: true, constrained: true),
    ] {
        await coordinator.updateNetworkPath(path)
        await coordinator.refreshDueSubscriptions()
    }
    #expect(await fetcher.fetchCount(for: url) == 0)

    await coordinator.updateNetworkPath(RefreshNetworkPath(available: true))
    #expect(await fetcher.fetchCount(for: url) == 1)
    await coordinator.updateNetworkPath(RefreshNetworkPath(available: true, expensive: true))
    await coordinator.refreshAll()
    #expect(await fetcher.fetchCount(for: url) == 2)
}
