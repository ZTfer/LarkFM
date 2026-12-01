import Foundation
import Testing
@testable import LarkFMCore
@testable import LarkFMInfrastructure

struct SyncLocalBridgeMergeTests {
    @Test func redactedCatalogKeepsLocalURLsAndRekeysCloudMappings() async throws {
        let f = try await Fixture.make()
        try await f.bridge.mergePodcasts([[
            "id": "new-podcast", "legacy_id": f.cloudPodcastID, "title": "Redacted Podcast",
        ]])
        try await f.bridge.mergeEpisodes([[
            "id": "new-episode", "legacy_id": f.cloudEpisodeID, "podcast_id": "new-podcast",
            "guid": "legacy-redacted:placeholder", "title": "Redacted Episode",
        ]])
        #expect(try await f.syncStore.fetchPodcastMap(cloudID: "new-podcast")?.feedKey == f.feedKey)
        #expect(try await f.syncStore.fetchEpisodeMap(cloudID: "new-episode")?.episodeKey == f.episode.episodeKey)
        #expect(try await f.repo.episode(feedKey: f.feedKey, episodeKey: f.episode.episodeKey)?.enclosureURL ==
                f.episode.enclosureURL)
        #expect(try await f.bridge.podcastPushRows(since: nil).first?["rss_urls"] ==
                SyncCloudCodec.encodeJSONArray([f.feedURL.absoluteString]))
    }

    @Test func firstPullActivatesSubscriptionFromCloudCatalogOnly() async throws {
        let store = try PersistenceStore.open(PersistenceStoreConfiguration(inMemory: true))
        let subscriptions = store.makeSubscriptionRepository()
        let bridge = SyncLocalBridge(
            syncStore: store.makeSyncStore(), subscriptions: subscriptions,
            favorites: store.makeFavoriteRepository(), history: store.makeListeningHistoryRepository(),
            queue: store.makeQueueRepository(), episodeState: store.makeEpisodeStateRepository()
        )
        let url = "https://flutter.example.test/feed.xml"
        let date = "2026-10-29T12:00:00Z"
        try await bridge.prepareCycle(userID: "flutter-user", since: nil)
        try await bridge.mergePodcasts([[
            "id": "cloud-podcast", "itunes_id": "7318", "title": "Flutter Show",
            "rss_urls": SyncCloudCodec.encodeJSONArray([url])
        ]])
        #expect(try await subscriptions.listSubscriptions().isEmpty)
        try await bridge.mergeSubscriptions([["podcast_id": "cloud-podcast", "subscribed_at": date]])
        let imported = try #require(try await subscriptions.listSubscriptions().first)
        #expect(imported.feed?.title == "Flutter Show")
        #expect(imported.subscribedAt == SyncCloudCodec.parseDate(date))
        #expect(!imported.autoDownloadEnabled)
    }

    private struct Fixture {
        let store: PersistenceStore
        let repo: SubscriptionStore
        let syncStore: SyncBookkeepingStore
        let favorites: FavoriteStore
        let history: ListeningHistoryStore
        let queue: QueueStore
        let episodeState: EpisodeStateStore
        let bridge: SyncLocalBridge
        let feedURL: URL
        let feedKey: FeedKey
        let episode: EpisodeSnapshot
        let cloudPodcastID: String
        let cloudEpisodeID: String

        static func make(
            host: String = "bridge-merge.test",
            guid: String = "guid-merge-1",
            userID: String = "u1"
        ) async throws -> Fixture {
            let store = try PersistenceStore.open(PersistenceStoreConfiguration(inMemory: true))
            let repo = store.makeSubscriptionRepository()
            let syncStore = store.makeSyncStore()
            let favorites = store.makeFavoriteRepository()
            let history = store.makeListeningHistoryRepository()
            let queue = store.makeQueueRepository()
            let episodeState = store.makeEpisodeStateRepository()

            let feedURL = URL(string: "https://\(host)/feed.xml")!
            let parsed = ParsedFeed(
                title: "Local Title",
                link: nil,
                summary: "local summary",
                author: "Local Author",
                artworkURL: nil,
                episodes: [
                    ParsedEpisode(
                        episodeKey: EpisodeKey.resolve(
                            guid: guid,
                            link: nil,
                            enclosureURL: "https://cdn.example/\(guid).mp3",
                            title: "Local Ep",
                            pubDate: Date(timeIntervalSince1970: 1_700_000_000)
                        )!,
                        title: "Local Ep",
                        guid: guid,
                        enclosureURL: "https://cdn.example/\(guid).mp3",
                        pubDate: Date(timeIntervalSince1970: 1_700_000_000),
                        durationMs: 1_000,
                        summary: "local ep"
                    ),
                ],
                skippedCount: 0
            )
            let sub = try await repo.confirmSubscribe(feedURL: feedURL, parsed: parsed)
            let episodes = try await repo.listEpisodes(feedKey: sub.feedKey, limit: 10, offset: 0)
            let episode = try #require(episodes.first)

            let cloudPodcastID = "pod-\(host)"
            let cloudEpisodeID = "ep-\(guid)"
            try await syncStore.upsertPodcastMap(
                CloudPodcastMap(
                    feedKey: sub.feedKey,
                    cloudPodcastID: cloudPodcastID,
                    feedURL: feedURL.absoluteString,
                    itunesID: SyncConflictPolicy.syntheticItunesID(for: sub.feedKey)
                )
            )
            try await syncStore.upsertEpisodeMap(
                CloudEpisodeMap(
                    feedKey: sub.feedKey,
                    episodeKey: episode.episodeKey,
                    cloudEpisodeID: cloudEpisodeID,
                    cloudPodcastID: cloudPodcastID
                )
            )

            let bridge = SyncLocalBridge(
                syncStore: syncStore,
                subscriptions: repo,
                favorites: favorites,
                history: history,
                queue: queue,
                episodeState: episodeState
            )
            try await bridge.prepareCycle(userID: userID, since: nil)

            return Fixture(
                store: store,
                repo: repo,
                syncStore: syncStore,
                favorites: favorites,
                history: history,
                queue: queue,
                episodeState: episodeState,
                bridge: bridge,
                feedURL: feedURL,
                feedKey: sub.feedKey,
                episode: episode,
                cloudPodcastID: cloudPodcastID,
                cloudEpisodeID: cloudEpisodeID
            )
        }
    }

    @Test func podcastMergeLWWRespectsLastUpdated() async throws {
        let fx = try await Fixture.make(host: "lww-pod.test")
        // Local catalog stamp is ~now from confirmSubscribe; older cloud must not clobber.
        let older = SyncCloudCodec.formatDate(Date(timeIntervalSince1970: 1_000))
        try await fx.bridge.mergePodcasts([
            [
                SyncCloudCodec.id: fx.cloudPodcastID,
                SyncCloudCodec.itunesID: SyncConflictPolicy.syntheticItunesID(for: fx.feedKey),
                SyncCloudCodec.title: "Cloud Older",
                SyncCloudCodec.rssURLs: SyncCloudCodec.encodeJSONArray([fx.feedURL.absoluteString]),
                SyncCloudCodec.lastUpdated: older,
            ],
        ])
        let afterOld = try #require(try await fx.repo.fetchSubscription(feedKey: fx.feedKey)?.feed)
        #expect(afterOld.title == "Local Title")

        let newer = SyncCloudCodec.formatDate(Date().addingTimeInterval(3_600))
        try await fx.bridge.mergePodcasts([
            [
                SyncCloudCodec.id: fx.cloudPodcastID,
                SyncCloudCodec.itunesID: "itunes-real-1",
                SyncCloudCodec.title: "Cloud Newer",
                SyncCloudCodec.rssURLs: SyncCloudCodec.encodeJSONArray([fx.feedURL.absoluteString]),
                SyncCloudCodec.lastUpdated: newer,
            ],
        ])
        let afterNew = try #require(try await fx.repo.fetchSubscription(feedKey: fx.feedKey)?.feed)
        #expect(afterNew.title == "Cloud Newer")
        let map = try #require(try await fx.syncStore.fetchPodcastMap(feedKey: fx.feedKey))
        #expect(map.itunesID == "itunes-real-1")
    }

    @Test func episodeMergeLWWUpdatesContentWhenCloudNewer() async throws {
        let fx = try await Fixture.make(host: "lww-ep.test", guid: "guid-lww-ep")
        // Seed a local content stamp so older cloud loses.
        _ = try await fx.repo.upsertCatalogEpisode(
            feedKey: fx.feedKey,
            title: "Local Ep",
            guid: "guid-lww-ep",
            link: nil,
            enclosureURL: "https://cdn.example/guid-lww-ep.mp3",
            pubDate: Date(timeIntervalSince1970: 1_700_000_000),
            durationMs: 1_000,
            summary: "local",
            contentUpdatedAt: Date().addingTimeInterval(-60)
        )

        let older = SyncCloudCodec.formatDate(Date().addingTimeInterval(-3_600))
        try await fx.bridge.mergeEpisodes([
            [
                SyncCloudCodec.id: fx.cloudEpisodeID,
                SyncCloudCodec.podcastID: fx.cloudPodcastID,
                SyncCloudCodec.guid: "guid-lww-ep",
                SyncCloudCodec.title: "Cloud Old Ep",
                SyncCloudCodec.audioURL: "https://cdn.example/old.mp3",
                SyncCloudCodec.duration: "999",
                SyncCloudCodec.updatedAt: older,
            ],
        ])
        var page = try await fx.repo.listEpisodes(feedKey: fx.feedKey, limit: 10, offset: 0)
        #expect(page.first?.title == "Local Ep")
        #expect(page.first?.enclosureURL == "https://cdn.example/guid-lww-ep.mp3")

        let newerStamp = Date().addingTimeInterval(3_600)
        let newer = SyncCloudCodec.formatDate(newerStamp)
        try await fx.bridge.mergeEpisodes([
            [
                SyncCloudCodec.id: fx.cloudEpisodeID,
                SyncCloudCodec.podcastID: fx.cloudPodcastID,
                SyncCloudCodec.guid: "guid-lww-ep",
                SyncCloudCodec.title: "Cloud New Ep",
                SyncCloudCodec.audioURL: "https://cdn.example/new.mp3",
                SyncCloudCodec.duration: "5555",
                SyncCloudCodec.updatedAt: newer,
            ],
        ])
        page = try await fx.repo.listEpisodes(feedKey: fx.feedKey, limit: 10, offset: 0)
        #expect(page.first?.title == "Cloud New Ep")
        #expect(page.first?.enclosureURL == "https://cdn.example/new.mp3")
        #expect(page.first?.durationMs == 5_555_000)
        #expect(abs((page.first?.contentUpdatedAt?.timeIntervalSince1970 ?? 0) - newerStamp.timeIntervalSince1970) < 1)
    }

    @Test func historyMergeWritesHistoryAndEpisodeState() async throws {
        let fx = try await Fixture.make(host: "hist.test", guid: "guid-hist")
        let listened = Date(timeIntervalSince1970: 4_000)
        try await fx.bridge.mergePlaybackHistory([
            [
                SyncCloudCodec.id: "hist-row-1",
                SyncCloudCodec.episodeID: fx.cloudEpisodeID,
                SyncCloudCodec.title: "Local Ep",
                SyncCloudCodec.lastUpdateTime: SyncCloudCodec.formatDate(listened),
                SyncCloudCodec.lastPlayedPositionMs: "12345",
                SyncCloudCodec.isPlayed: "true",
                SyncCloudCodec.status: "completed",
                SyncCloudCodec.playProgress: "0.5",
            ],
        ])

        let items = try await fx.history.listHistory(limit: 10)
        #expect(items.count == 1)
        #expect(items.first?.lastListenedAt.timeIntervalSince1970 == 4_000)

        let state = try await fx.episodeState.fetchState(
            feedKey: fx.feedKey,
            episodeKey: fx.episode.episodeKey
        )
        #expect(state?.positionMs == 12345)
        #expect(state?.isCompleted == true)

        let rowMap = try await fx.syncStore.cloudRowMap(userID: "u1", key: SyncMetaKey.historyCloudRows)
        #expect(rowMap[fx.episode.compositeKeyForSync] == "hist-row-1")
    }

    @Test func queueMergeKeepsLocalPositionAndAddsNewCloudItem() async throws {
        let fx = try await Fixture.make(host: "queue-lw.test", guid: "guid-q1")
        _ = try await fx.queue.addToEnd(
            QueueEntrySnapshot(
                feedKey: fx.feedKey,
                episodeKey: fx.episode.episodeKey,
                title: fx.episode.title,
                enclosureURL: fx.episode.enclosureURL,
                durationMs: fx.episode.durationMs,
                sortIndex: 0
            )
        )
        // Bump local order so cloud position=99 must not overwrite.
        try await fx.queue.move(fromOffsets: IndexSet(integer: 0), toOffset: 0)
        let before = try #require(try await fx.queue.listQueue().first)
        let localSort = before.sortIndex

        try await fx.bridge.mergeQueueItems([
            [
                SyncCloudCodec.id: "q-row-1",
                SyncCloudCodec.episodeID: fx.cloudEpisodeID,
                SyncCloudCodec.position: "99",
            ],
        ])
        let after = try #require(try await fx.queue.listQueue().first)
        #expect(after.sortIndex == localSort)
        let rowMap = try await fx.syncStore.cloudRowMap(userID: "u1", key: SyncMetaKey.queueCloudRows)
        #expect(rowMap[before.compositeKey] == "q-row-1")

        // Second episode only on cloud → insert.
        let guid2 = "guid-q2"
        _ = try await fx.repo.upsertCatalogEpisode(
            feedKey: fx.feedKey,
            title: "Ep2",
            guid: guid2,
            link: nil,
            enclosureURL: "https://cdn.example/q2.mp3",
            pubDate: Date(),
            durationMs: 2000,
            summary: nil,
            contentUpdatedAt: Date()
        )
        let ep2 = try #require(
            try await fx.repo.listEpisodes(feedKey: fx.feedKey, limit: 10, offset: 0)
                .first { $0.guid == guid2 }
        )
        try await fx.syncStore.upsertEpisodeMap(
            CloudEpisodeMap(
                feedKey: fx.feedKey,
                episodeKey: ep2.episodeKey,
                cloudEpisodeID: "ep-q2",
                cloudPodcastID: fx.cloudPodcastID
            )
        )
        try await fx.bridge.mergeQueueItems([
            [
                SyncCloudCodec.id: "q-row-1",
                SyncCloudCodec.episodeID: fx.cloudEpisodeID,
                SyncCloudCodec.position: "0",
            ],
            [
                SyncCloudCodec.id: "q-row-2",
                SyncCloudCodec.episodeID: "ep-q2",
                SyncCloudCodec.position: "1",
                SyncCloudCodec.title: "Ep2",
            ],
        ])
        let queue = try await fx.queue.listQueue()
        #expect(queue.count == 2)
        #expect(queue.contains { $0.episodeKey == ep2.episodeKey })
    }

    @Test func emptyFavoritePullMirrorDeletesKnownCloudRowsOnly() async throws {
        let fx = try await Fixture.make(host: "fav-empty.test", guid: "guid-fav-known")
        try await fx.favorites.addFavorite(
            FavoriteSnapshot(
                feedKey: fx.feedKey,
                episodeKey: fx.episode.episodeKey,
                title: fx.episode.title,
                enclosureURL: fx.episode.enclosureURL
            )
        )
        // Local-only favorite without cloud row id.
        let localOnlyGuid = "guid-fav-local"
        _ = try await fx.repo.upsertCatalogEpisode(
            feedKey: fx.feedKey,
            title: "Local Only",
            guid: localOnlyGuid,
            link: nil,
            enclosureURL: "https://cdn.example/local.mp3",
            pubDate: Date(),
            durationMs: 100,
            summary: nil,
            contentUpdatedAt: Date()
        )
        let localOnly = try #require(
            try await fx.repo.listEpisodes(feedKey: fx.feedKey, limit: 10, offset: 0)
                .first { $0.guid == localOnlyGuid }
        )
        try await fx.favorites.addFavorite(
            FavoriteSnapshot(
                feedKey: localOnly.feedKey,
                episodeKey: localOnly.episodeKey,
                title: localOnly.title,
                enclosureURL: localOnly.enclosureURL
            )
        )
        try await fx.syncStore.saveCloudRowMap(
            [fx.episode.compositeKeyForSync: "fav-row-known"],
            userID: "u1",
            key: SyncMetaKey.favoriteCloudRows
        )

        try await fx.bridge.mergeFavorites([])
        let remaining = try await fx.favorites.listFavorites()
        #expect(remaining.count == 1)
        #expect(remaining.first?.episodeKey == localOnly.episodeKey)
    }

    @Test func pushChangedSinceFiltersUnchangedRows() async throws {
        let fx = try await Fixture.make(host: "since.test", guid: "guid-since")
        let old = Date(timeIntervalSince1970: 500)
        // Cursor after local feed.updatedAt (~now) so unchanged mapped rows are skipped.
        let since = Date().addingTimeInterval(3_600)

        _ = try await fx.repo.upsertCatalogEpisode(
            feedKey: fx.feedKey,
            title: fx.episode.title,
            guid: "guid-since",
            link: nil,
            enclosureURL: fx.episode.enclosureURL,
            pubDate: fx.episode.pubDate,
            durationMs: fx.episode.durationMs,
            summary: nil,
            contentUpdatedAt: old
        )
        try await fx.history.upsertHistory(
            ListeningHistorySnapshot(
                feedKey: fx.feedKey,
                episodeKey: fx.episode.episodeKey,
                title: fx.episode.title,
                enclosureURL: fx.episode.enclosureURL,
                durationMs: fx.episode.durationMs,
                lastListenedAt: old
            )
        )
        try await fx.favorites.addFavorite(
            FavoriteSnapshot(
                feedKey: fx.feedKey,
                episodeKey: fx.episode.episodeKey,
                title: fx.episode.title,
                enclosureURL: fx.episode.enclosureURL,
                favoritedAt: old
            )
        )
        try await fx.syncStore.saveCloudRowMap(
            [fx.episode.compositeKeyForSync: "hist-row"],
            userID: "u1",
            key: SyncMetaKey.historyCloudRows
        )
        try await fx.syncStore.saveCloudRowMap(
            [fx.episode.compositeKeyForSync: "fav-row"],
            userID: "u1",
            key: SyncMetaKey.favoriteCloudRows
        )

        #expect(try await fx.bridge.podcastPushRows(since: since).isEmpty)
        #expect(try await fx.bridge.episodePushRows(since: since).isEmpty)
        #expect(try await fx.bridge.historyPushRows(since: since).isEmpty)
        #expect(try await fx.bridge.favoritePushRows(since: since).isEmpty)

        let bumpedAt = since.addingTimeInterval(60)
        _ = try await fx.repo.upsertCatalogFeed(
            feedURL: fx.feedURL,
            title: "Bumped",
            author: nil,
            summary: nil,
            artworkURL: nil,
            contentUpdatedAt: bumpedAt
        )
        #expect(try await fx.bridge.podcastPushRows(since: since).count == 1)
    }

    @Test func applyPushResultsPersistCloudMapsAndRowIDs() async throws {
        let fx = try await Fixture.make(host: "apply.test", guid: "guid-apply")
        let itunes = SyncConflictPolicy.syntheticItunesID(for: fx.feedKey)

        try await fx.bridge.applyPodcastPushResults([
            [
                SyncCloudCodec.id: "pod-applied",
                SyncCloudCodec.itunesID: itunes,
                SyncCloudCodec.rssURLs: SyncCloudCodec.encodeJSONArray([fx.feedURL.absoluteString]),
            ],
        ])
        #expect(try await fx.syncStore.fetchPodcastMap(feedKey: fx.feedKey)?.cloudPodcastID == "pod-applied")

        _ = try await fx.bridge.episodePushRows(since: nil)
        try await fx.bridge.applyEpisodePushResults([
            [
                SyncCloudCodec.id: "ep-applied",
                SyncCloudCodec.podcastID: "pod-applied",
                SyncCloudCodec.guid: "guid-apply",
                SyncCloudCodec.title: fx.episode.title,
                SyncCloudCodec.audioURL: fx.episode.enclosureURL ?? "",
            ],
        ])
        #expect(
            try await fx.syncStore.fetchEpisodeMap(compositeKey: fx.episode.compositeKeyForSync)?
                .cloudEpisodeID == "ep-applied"
        )

        try await fx.bridge.applyFavoritePushResults([
            [SyncCloudCodec.id: "fav-applied", SyncCloudCodec.episodeID: "ep-applied"],
        ])
        try await fx.bridge.applyQueuePushResults([
            [SyncCloudCodec.id: "q-applied", SyncCloudCodec.episodeID: "ep-applied"],
        ])
        try await fx.bridge.applyHistoryPushResults([
            [SyncCloudCodec.id: "h-applied", SyncCloudCodec.episodeID: "ep-applied"],
        ])
        let favMap = try await fx.syncStore.cloudRowMap(userID: "u1", key: SyncMetaKey.favoriteCloudRows)
        let qMap = try await fx.syncStore.cloudRowMap(userID: "u1", key: SyncMetaKey.queueCloudRows)
        let hMap = try await fx.syncStore.cloudRowMap(userID: "u1", key: SyncMetaKey.historyCloudRows)
        #expect(favMap[fx.episode.compositeKeyForSync] == "fav-applied")
        #expect(qMap[fx.episode.compositeKeyForSync] == "q-applied")
        #expect(hMap[fx.episode.compositeKeyForSync] == "h-applied")
    }

    @Test func subscriptionPushResolvesLocalTombstoneAndNotesLastPushed() async throws {
        let fx = try await Fixture.make(host: "sub-push.test")
        try await fx.syncStore.recordTombstone(
            kind: .subscription,
            cloudID: fx.cloudPodcastID,
            userID: "u1"
        )
        try await fx.bridge.prepareCycle(userID: "u1", since: nil)

        let rows = try await fx.bridge.subscriptionPushRows(since: nil)
        #expect(rows.contains { $0[SyncCloudCodec.podcastID] == fx.cloudPodcastID })
        let pending = try await fx.syncStore.pendingTombstones(kind: .subscription, userID: "u1")
        #expect(!pending.contains(fx.cloudPodcastID))

        try await fx.bridge.noteSubscriptionsPushed(cloudPodcastIDs: [fx.cloudPodcastID])
        let last = try await fx.syncStore.lastPushedSubscriptionIDs(userID: "u1")
        #expect(last.contains(fx.cloudPodcastID))
    }

    @Test func historyAndQueuePushRowsIncludeMappedLocalState() async throws {
        let fx = try await Fixture.make(host: "push-rows.test", guid: "guid-push-rows")
        let listenedAt = Date(timeIntervalSince1970: 1_710_000_000)
        try await fx.episodeState.upsertProgress(
            EpisodeStateSnapshot(
                feedKey: fx.feedKey,
                episodeKey: fx.episode.episodeKey,
                positionMs: 500,
                durationMs: 1_000,
                isCompleted: false,
                lastPlayedAt: listenedAt,
                title: fx.episode.title,
                enclosureURL: fx.episode.enclosureURL
            )
        )
        try await fx.history.upsertHistory(
            ListeningHistorySnapshot(
                feedKey: fx.feedKey,
                episodeKey: fx.episode.episodeKey,
                title: fx.episode.title,
                enclosureURL: fx.episode.enclosureURL,
                durationMs: 1_000,
                lastListenedAt: listenedAt
            )
        )
        try await fx.favorites.addFavorite(
            FavoriteSnapshot(
                feedKey: fx.feedKey,
                episodeKey: fx.episode.episodeKey,
                title: fx.episode.title,
                enclosureURL: fx.episode.enclosureURL,
                favoritedAt: listenedAt
            )
        )
        _ = try await fx.queue.addToEnd(
            QueueEntrySnapshot(
                feedKey: fx.feedKey,
                episodeKey: fx.episode.episodeKey,
                title: fx.episode.title,
                enclosureURL: fx.episode.enclosureURL ?? "",
                durationMs: 1_000,
                sortIndex: 0
            )
        )

        let history = try await fx.bridge.historyPushRows(since: nil)
        let historyRow = try #require(history.first)
        #expect(historyRow[SyncCloudCodec.episodeID] == fx.cloudEpisodeID)
        #expect(historyRow[SyncCloudCodec.playProgress] == "0.5")
        #expect(historyRow[SyncCloudCodec.isPlayed] == "false")
        #expect(historyRow[SyncCloudCodec.status] == "playing")
        #expect(historyRow[SyncCloudCodec.lastPlayedPositionMs] == "500")
        #expect(historyRow[SyncCloudCodec.podcastItunesID]?.isEmpty == false)

        let favorites = try await fx.bridge.favoritePushRows(since: nil)
        #expect(favorites.first?[SyncCloudCodec.episodeID] == fx.cloudEpisodeID)
        #expect(favorites.first?[SyncCloudCodec.episodeGuid] == fx.episode.guid)

        let queue = try await fx.bridge.queuePushRows(since: Date())
        #expect(queue.first?[SyncCloudCodec.episodeID] == fx.cloudEpisodeID)
        #expect(queue.first?[SyncCloudCodec.position] == "0")
        #expect(queue.first?[SyncCloudCodec.podcastItunesID]?.isEmpty == false)
    }
}

private extension EpisodeSnapshot {
    var compositeKeyForSync: String { "\(feedKey.rawValue)|\(episodeKey.rawValue)" }
}
