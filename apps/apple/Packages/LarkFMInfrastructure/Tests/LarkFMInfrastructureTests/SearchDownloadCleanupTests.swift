import Foundation
import Testing
@testable import LarkFMInfrastructure
import LarkFMCore

@Test func localTitleSearchMatchesChineseAndLatinAndIgnoresEmpty() async throws {
    let configuration = PersistenceStoreConfiguration(inMemory: true)
    let store = try PersistenceStore.open(configuration)
    let repo = store.makeSubscriptionRepository()
    let feedURL = URL(string: "https://example.com/search-podcast.xml")!
    let parsed = ParsedFeed(
        title: "科技早报 Tech Morning",
        link: nil,
        summary: "",
        author: "Host",
        artworkURL: nil,
        episodes: [
            ParsedEpisode(
                episodeKey: EpisodeKey(rawValue: "e1", source: .guid),
                title: "第一集：开场白",
                guid: "e1",
                link: nil,
                enclosureURL: "https://cdn.example.com/1.mp3",
                pubDate: Date(),
                durationMs: 1000,
                summary: nil,
                author: nil
            ),
            ParsedEpisode(
                episodeKey: EpisodeKey(rawValue: "e2", source: .guid),
                title: "Swift Concurrency Notes",
                guid: "e2",
                link: nil,
                enclosureURL: "https://cdn.example.com/2.mp3",
                pubDate: Date(),
                durationMs: 1000,
                summary: nil,
                author: nil
            ),
        ],
        skippedCount: 0
    )
    _ = try await repo.confirmSubscribe(feedURL: feedURL, parsed: parsed)

    let chinese = try await repo.searchTitles(query: "开场", limit: 20)
    #expect(chinese.contains { $0.title.contains("开场白") })

    let latin = try await repo.searchTitles(query: "swift", limit: 20)
    #expect(latin.contains { $0.title.lowercased().contains("swift") })

    let podcast = try await repo.searchTitles(query: "tech", limit: 20)
    #expect(podcast.contains { $0.kind == .podcast })

    let empty = try await repo.searchTitles(query: "   ", limit: 20)
    #expect(empty.isEmpty)
}

@Test @MainActor func downloadCompletesAtomicallyAndPrefersLocalFile() async throws {
    let configuration = PersistenceStoreConfiguration(inMemory: true)
    let store = try PersistenceStore.open(configuration)
    let downloadStore = store.makeDownloadRepository()
    let files = try DownloadFileStore.temporaryRoot()
    let payload = Data("audio-bytes".utf8)
    let coordinator = DownloadCoordinator(
        store: downloadStore,
        files: files,
        transport: ScriptedDownloadTransport(script: .succeed(payload))
    )

    let feed = FeedKey(rawValue: "feed-dl")
    let episode = EpisodeKey(rawValue: "ep-dl", source: .guid)
    let enqueued = await coordinator.enqueue(
        feedKey: feed,
        episodeKey: episode,
        title: "Episode",
        enclosureURL: "https://cdn.example.com/ep.mp3"
    )
    #expect(enqueued)

    try await waitUntil(timeout: 2) {
        (try? await downloadStore.listAssets().first?.isValid) == true
    }

    let assets = try await downloadStore.listAssets()
    #expect(assets.count == 1)
    let relative = try #require(assets[0].relativePath)
    #expect(files.fileExists(relativePath: relative))
    #expect((try await downloadStore.listJobs()).isEmpty)

    let local = await coordinator.localFileURL(feedKey: feed, episodeKey: episode)
    #expect(local != nil)

    // Missing file invalidates asset.
    try files.removeRelativePath(relative)
    let missing = await coordinator.localFileURL(feedKey: feed, episodeKey: episode)
    #expect(missing == nil)
    let invalidated = try await downloadStore.fetchAsset(feedKey: feed, episodeKey: episode)
    #expect(invalidated?.isValid == false)
}

@Test @MainActor func downloadBatchDedupsAndAutoDownloadRespectsRules() async throws {
    let configuration = PersistenceStoreConfiguration(inMemory: true)
    let store = try PersistenceStore.open(configuration)
    let downloadStore = store.makeDownloadRepository()
    let files = try DownloadFileStore.temporaryRoot()
    let coordinator = DownloadCoordinator(
        store: downloadStore,
        files: files,
        transport: ScriptedDownloadTransport(script: .succeed(Data("x".utf8)))
    )

    let feed = FeedKey(rawValue: "feed-auto")
    let withDate = EpisodeSnapshot(
        feedKey: feed,
        episodeKey: EpisodeKey(rawValue: "new-1", source: .guid),
        title: "New",
        pubDate: Date(),
        enclosureURL: "https://cdn.example.com/n1.mp3"
    )
    let noDate = EpisodeSnapshot(
        feedKey: feed,
        episodeKey: EpisodeKey(rawValue: "new-2", source: .guid),
        title: "NoDate",
        pubDate: nil,
        enclosureURL: "https://cdn.example.com/n2.mp3"
    )

    let first = await coordinator.enqueueBatch([withDate, withDate, noDate])
    #expect(first.added == 2)
    #expect(first.alreadyPresent == 1)

    try await waitUntil(timeout: 2) {
        (try? await downloadStore.listAssets().filter(\.isValid).count) == 2
    }

    // Seed a paused job that auto-download must not replace.
    let pausedEpisode = EpisodeKey(rawValue: "paused", source: .guid)
    try await downloadStore.upsertJob(
        DownloadJobSnapshot(
            feedKey: feed,
            episodeKey: pausedEpisode,
            title: "Paused",
            enclosureURL: "https://cdn.example.com/paused.mp3",
            status: .paused,
            progress: 0.2
        )
    )
    await coordinator.reconcileOnLaunch()

    let beforePaused = try await downloadStore.fetchJob(feedKey: feed, episodeKey: pausedEpisode)
    #expect(beforePaused?.status == .paused)

    let undatedAuto = EpisodeSnapshot(
        feedKey: feed,
        episodeKey: EpisodeKey(rawValue: "undated-auto", source: .guid),
        title: "Undated",
        pubDate: nil,
        enclosureURL: "https://cdn.example.com/undated.mp3"
    )
    await coordinator.applyAutoDownload(
        subscription: SubscriptionSnapshot(
            feedKey: feed,
            status: .active,
            autoDownloadEnabled: true,
            autoDownloadLimit: .five
        ),
        newlyInserted: [
            EpisodeSnapshot(
                feedKey: feed,
                episodeKey: pausedEpisode,
                title: "Paused",
                pubDate: Date(),
                enclosureURL: "https://cdn.example.com/paused.mp3"
            ),
            undatedAuto,
            EpisodeSnapshot(
                feedKey: feed,
                episodeKey: EpisodeKey(rawValue: "fresh", source: .guid),
                title: "Fresh",
                pubDate: Date(),
                enclosureURL: "https://cdn.example.com/fresh.mp3"
            ),
        ]
    )

    let stillPaused = try await downloadStore.fetchJob(feedKey: feed, episodeKey: pausedEpisode)
    #expect(stillPaused?.status == .paused)

    // Episodes without pubDate must not be auto-enqueued.
    let undatedJob = try await downloadStore.fetchJob(
        feedKey: feed,
        episodeKey: EpisodeKey(rawValue: "undated-auto", source: .guid)
    )
    #expect(undatedJob == nil)

    try await waitUntil(timeout: 2) {
        let key = EpisodeKey(rawValue: "fresh", source: .guid)
        if (try? await downloadStore.fetchAsset(feedKey: feed, episodeKey: key)?.isValid) == true {
            return true
        }
        return (try? await downloadStore.fetchJob(feedKey: feed, episodeKey: key)) != nil
    }

    await coordinator.applyAutoDownload(
        subscription: SubscriptionSnapshot(
            feedKey: feed,
            status: .active,
            autoDownloadEnabled: false,
            autoDownloadLimit: .one
        ),
        newlyInserted: [
            EpisodeSnapshot(
                feedKey: feed,
                episodeKey: EpisodeKey(rawValue: "should-not", source: .guid),
                title: "Nope",
                pubDate: Date(),
                enclosureURL: "https://cdn.example.com/nope.mp3"
            ),
        ]
    )
    let nope = try await downloadStore.fetchJob(
        feedKey: feed,
        episodeKey: EpisodeKey(rawValue: "should-not", source: .guid)
    )
    #expect(nope == nil)
}

@Test @MainActor func cleanupProtectsCurrentPlaybackAndActiveJobs() async throws {
    let configuration = PersistenceStoreConfiguration(inMemory: true)
    let store = try PersistenceStore.open(configuration)
    let downloadStore = store.makeDownloadRepository()
    let files = try DownloadFileStore.temporaryRoot()
    let coordinator = DownloadCoordinator(
        store: downloadStore,
        files: files,
        transport: ScriptedDownloadTransport(script: .succeed(Data("audio".utf8)))
    )

    let feed = FeedKey(rawValue: "feed-clean")
    let playing = EpisodeKey(rawValue: "playing", source: .guid)
    let other = EpisodeKey(rawValue: "other", source: .guid)

    for key in [playing, other] {
        _ = await coordinator.enqueue(
            feedKey: feed,
            episodeKey: key,
            title: key.rawValue,
            enclosureURL: "https://cdn.example.com/\(key.rawValue).mp3"
        )
    }
    // Wait until assets are valid AND jobs cleared — otherwise CleanupService
    // treats in-flight jobs as protected and skips every candidate.
    try await waitUntil(timeout: 2) {
        let assets = (try? await downloadStore.listAssets().filter(\.isValid).count) == 2
        let storeJobsEmpty = (try? await downloadStore.listJobs().isEmpty) == true
        return assets && storeJobsEmpty && coordinator.jobs.isEmpty
    }

    let cleanup = CleanupService(
        downloads: coordinator,
        store: downloadStore,
        files: files,
        episodeState: { nil },
        currentPlayback: {
            EpisodePlaybackIdentity(
                feedKey: feed,
                episodeKey: playing,
                title: "playing",
                enclosureURL: URL(string: "https://cdn.example.com/playing.mp3")!
            )
        },
        subscriptionEpisodes: { _ in [] }
    )

    let report = await cleanup.perform(.podcast(feed))
    #expect(report.removedFiles == 1)
    #expect(report.skippedProtected == 1)
    let remaining = try await downloadStore.listAssets().filter(\.isValid)
    #expect(remaining.count == 1)
    #expect(remaining[0].episodeKey.rawValue == "playing")
}

@Test @MainActor func searchServiceDropsStaleGeneration() async throws {
    let configuration = PersistenceStoreConfiguration(inMemory: true)
    let store = try PersistenceStore.open(configuration)
    let repo = store.makeSubscriptionRepository()
    _ = try await repo.upsertFeedAndSubscribe(
        url: URL(string: "https://example.com/gen.xml")!,
        title: "Generation Podcast",
        author: nil
    )

    let search = LocalSearchService { repo }
    search.updateQuery("Generation")
    search.updateQuery("zzzz-no-match")
    try await Task.sleep(nanoseconds: 100_000_000)
    #expect(search.hits.isEmpty)
    #expect(search.query == "zzzz-no-match")
}

@Test func diagnosticsExporterOmitsSecrets() {
    let text = DiagnosticsExporter.export(
        phase: "ready",
        libraryRevision: 1,
        queueRevision: 2,
        downloadRevision: 3,
        jobCount: 0,
        assetCount: 1,
        refreshInterval: "60",
        continuousPlay: true,
        autoDownloadDefault: false
    )
    #expect(text.contains("LarkFM Diagnostics"))
    #expect(!text.lowercased().contains("token"))
    #expect(!text.contains("https://"))
}

@Test func refreshApplyResultTracksOnlyInsertedEpisodes() async throws {
    let configuration = PersistenceStoreConfiguration(inMemory: true)
    let store = try PersistenceStore.open(configuration)
    let repo = store.makeSubscriptionRepository()
    let feedURL = URL(string: "https://example.com/refresh-diff.xml")!
    let first = ParsedFeed(
        title: "Diff",
        link: nil,
        summary: "",
        author: nil,
        artworkURL: nil,
        episodes: [
            ParsedEpisode(
                episodeKey: EpisodeKey(rawValue: "a", source: .guid),
                title: "A",
                guid: "a",
                link: nil,
                enclosureURL: "https://cdn.example.com/a.mp3",
                pubDate: Date(),
                durationMs: nil,
                summary: nil,
                author: nil
            ),
        ],
        skippedCount: 0
    )
    let subscribed = try await repo.confirmSubscribe(feedURL: feedURL, parsed: first)
    let second = ParsedFeed(
        title: "Diff",
        link: nil,
        summary: "",
        author: nil,
        artworkURL: nil,
        episodes: [
            ParsedEpisode(
                episodeKey: EpisodeKey(rawValue: "a", source: .guid),
                title: "A updated",
                guid: "a",
                link: nil,
                enclosureURL: "https://cdn.example.com/a.mp3",
                pubDate: Date(),
                durationMs: nil,
                summary: nil,
                author: nil
            ),
            ParsedEpisode(
                episodeKey: EpisodeKey(rawValue: "b", source: .guid),
                title: "B",
                guid: "b",
                link: nil,
                enclosureURL: "https://cdn.example.com/b.mp3",
                pubDate: Date(),
                durationMs: nil,
                summary: nil,
                author: nil
            ),
        ],
        skippedCount: 0
    )
    let applied = try await repo.applyRefresh(
        feedKey: subscribed.feedKey,
        parsed: second,
        finalURL: nil
    )
    #expect(applied.newlyInsertedEpisodes.map(\.episodeKey.rawValue) == ["b"])
}

@MainActor
private func waitUntil(timeout: TimeInterval, condition: @escaping @MainActor () async -> Bool) async throws {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if await condition() { return }
        try await Task.sleep(nanoseconds: 20_000_000)
    }
    Issue.record("Timed out waiting for condition")
}


@Test func searchPagesSeparateKindsAndPrioritizeTitleMatches() async throws {
    let store = try PersistenceStore.open(PersistenceStoreConfiguration(inMemory: true))
    let repository = store.makeSubscriptionRepository()
    for index in 0..<55 {
        let url = try #require(URL(string: "https://imported.example.test/\(index).rss"))
        _ = try await repository.upsertFeedAndSubscribe(url: url, title: "Common Podcast \(index)", author: nil)
    }
    let feed = try #require(URL(string: "https://other.example.test/feed.rss"))
    let episodes = [
        ParsedEpisode(
            episodeKey: EpisodeKey(rawValue: "summary", source: .guid), title: "Summary Hit",
            guid: "summary", pubDate: Date(timeIntervalSince1970: 200), summary: "<p>Common</p>"
        ),
        ParsedEpisode(
            episodeKey: EpisodeKey(rawValue: "title", source: .guid), title: "Common Episode",
            guid: "title", link: "https://other.example.test/episode", pubDate: Date(timeIntervalSince1970: 100)
        ),
    ]
    let saved = try await repository.confirmSubscribe(feedURL: feed, parsed: ParsedFeed(
        title: "Different Name", link: nil, summary: "", author: nil, artworkURL: nil,
        episodes: episodes, skippedCount: 0
    ))

    let podcasts = try await repository.searchPage(query: "common", kind: .podcast, limit: 50, offset: 0)
    #expect(podcasts.hits.count == 50)
    let next = try #require(podcasts.nextOffset)
    let remaining = try await repository.searchPage(query: "common", kind: .podcast, limit: 50, offset: next)
    #expect(remaining.hits.count == 5)
    #expect(remaining.nextOffset == nil)
    let results = try await repository.searchPage(query: "common", kind: .episode, limit: 50, offset: 0)
    #expect(results.hits.map(\.title) == ["Common Episode", "Summary Hit"])
    #expect(results.hits.first?.episodeLink == "https://other.example.test/episode")
    let lookup = try await repository.episodes(withIDs: ["\(saved.feedKey.rawValue)|title"])
    #expect(lookup.first?.link == results.hits.first?.episodeLink)
}
