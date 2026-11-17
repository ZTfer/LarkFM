import Foundation
import Testing
@testable import LarkFMCore
@testable import LarkFMInfrastructure

struct SyncLocalBridgeFieldTests {
    @Test func podcastPushUsesRssUrlsAndSyntheticItunesID() async throws {
        let store = try PersistenceStore.open(
            PersistenceStoreConfiguration(inMemory: true)
        )
        let repo = store.makeSubscriptionRepository()
        let syncStore = store.makeSyncStore()
        let favorites = store.makeFavoriteRepository()
        let history = store.makeListeningHistoryRepository()
        let queue = store.makeQueueRepository()

        let feedURL = URL(string: "https://bridge-field.test/feed.xml")!
        _ = try await repo.upsertFeedAndSubscribe(
            url: feedURL,
            title: "Field Show",
            author: "Host"
        )

        let bridge = SyncLocalBridge(
            syncStore: syncStore,
            subscriptions: repo,
            favorites: favorites,
            history: history,
            queue: queue
        )
        try await bridge.prepareCycle(userID: "u1", since: nil)
        let rows = try await bridge.podcastPushRows(since: nil)
        #expect(rows.count == 1)
        let row = try #require(rows.first)
        #expect(row[SyncCloudCodec.itunesID]?.hasPrefix("fk:") == true)
        #expect(row[SyncCloudCodec.rssURLs]?.contains("bridge-field.test") == true)
        #expect(row[SyncCloudCodec.title] == "Field Show")
        #expect(row[SyncCloudCodec.id] == nil)
        #expect(row[SyncCloudCodec.lastUpdated] != nil)
        #expect(row["feed_url"] == nil)
    }

    @Test func episodePushUsesAudioURLAndDurationNotMsAlias() async throws {
        let store = try PersistenceStore.open(
            PersistenceStoreConfiguration(inMemory: true)
        )
        let repo = store.makeSubscriptionRepository()
        let syncStore = store.makeSyncStore()
        let favorites = store.makeFavoriteRepository()
        let history = store.makeListeningHistoryRepository()
        let queue = store.makeQueueRepository()

        let feedURL = URL(string: "https://bridge-ep.test/feed.xml")!
        let parsed = ParsedFeed(
            title: "EP Show",
            link: nil,
            summary: "",
            author: nil,
            artworkURL: nil,
            episodes: [
                ParsedEpisode(
                    episodeKey: EpisodeKey.resolve(
                        guid: "guid-e1",
                        link: nil,
                        enclosureURL: "https://cdn.example/e1.mp3",
                        title: "E1",
                        pubDate: Date(timeIntervalSince1970: 1_700_000_000)
                    )!,
                    title: "E1",
                    guid: "guid-e1",
                    link: nil,
                    enclosureURL: "https://cdn.example/e1.mp3",
                    pubDate: Date(timeIntervalSince1970: 1_700_000_000),
                    durationMs: 12_345,
                    summary: "hello",
                    author: nil
                ),
            ],
            skippedCount: 0
        )
        let sub = try await repo.confirmSubscribe(feedURL: feedURL, parsed: parsed)
        try await syncStore.upsertPodcastMap(
            CloudPodcastMap(
                feedKey: sub.feedKey,
                cloudPodcastID: "pod-1",
                feedURL: feedURL.absoluteString,
                itunesID: SyncConflictPolicy.syntheticItunesID(for: sub.feedKey)
            )
        )

        let bridge = SyncLocalBridge(
            syncStore: syncStore,
            subscriptions: repo,
            favorites: favorites,
            history: history,
            queue: queue
        )
        try await bridge.prepareCycle(userID: "u1", since: nil)
        let rows = try await bridge.episodePushRows(since: nil)
        #expect(rows.count == 1)
        let row = try #require(rows.first)
        #expect(row[SyncCloudCodec.audioURL] == "https://cdn.example/e1.mp3")
        #expect(row[SyncCloudCodec.duration] == "12345")
        #expect(row["duration_ms"] == nil)
        #expect(row["enclosure_url"] == nil)
        #expect(row[SyncCloudCodec.guid] == "guid-e1")
        #expect(row[SyncCloudCodec.podcastID] == "pod-1")
    }

    @Test func favoriteMirrorDeleteHonorsCloudRowMap() async throws {
        let store = try PersistenceStore.open(
            PersistenceStoreConfiguration(inMemory: true)
        )
        let repo = store.makeSubscriptionRepository()
        let syncStore = store.makeSyncStore()
        let favorites = store.makeFavoriteRepository()
        let history = store.makeListeningHistoryRepository()
        let queue = store.makeQueueRepository()

        let feedURL = URL(string: "https://bridge-fav.test/feed.xml")!
        let parsed = ParsedFeed(
            title: "Fav Show",
            link: nil,
            summary: "",
            author: nil,
            artworkURL: nil,
            episodes: [
                ParsedEpisode(
                    episodeKey: EpisodeKey.resolve(
                        guid: "g-keep", link: nil, enclosureURL: "https://cdn.example/keep.mp3",
                        title: "Keep", pubDate: Date()
                    )!,
                    title: "Keep",
                    guid: "g-keep",
                    enclosureURL: "https://cdn.example/keep.mp3",
                    pubDate: Date(),
                    durationMs: 1000
                ),
                ParsedEpisode(
                    episodeKey: EpisodeKey.resolve(
                        guid: "g-drop", link: nil, enclosureURL: "https://cdn.example/drop.mp3",
                        title: "Drop", pubDate: Date()
                    )!,
                    title: "Drop",
                    guid: "g-drop",
                    enclosureURL: "https://cdn.example/drop.mp3",
                    pubDate: Date(),
                    durationMs: 1000
                ),
            ],
            skippedCount: 0
        )
        let sub = try await repo.confirmSubscribe(feedURL: feedURL, parsed: parsed)
        let episodes = try await repo.listEpisodes(feedKey: sub.feedKey, limit: 10, offset: 0)
        let keep = try #require(episodes.first { $0.guid == "g-keep" })
        let drop = try #require(episodes.first { $0.guid == "g-drop" })

        try await syncStore.upsertPodcastMap(
            CloudPodcastMap(feedKey: sub.feedKey, cloudPodcastID: "pod-fav", feedURL: feedURL.absoluteString)
        )
        try await syncStore.upsertEpisodeMap(
            CloudEpisodeMap(feedKey: sub.feedKey, episodeKey: keep.episodeKey, cloudEpisodeID: "ep-keep", cloudPodcastID: "pod-fav")
        )
        try await syncStore.upsertEpisodeMap(
            CloudEpisodeMap(feedKey: sub.feedKey, episodeKey: drop.episodeKey, cloudEpisodeID: "ep-drop", cloudPodcastID: "pod-fav")
        )

        try await favorites.addFavorite(
            FavoriteSnapshot(feedKey: keep.feedKey, episodeKey: keep.episodeKey, title: keep.title, enclosureURL: keep.enclosureURL)
        )
        try await favorites.addFavorite(
            FavoriteSnapshot(feedKey: drop.feedKey, episodeKey: drop.episodeKey, title: drop.title, enclosureURL: drop.enclosureURL)
        )
        let keepComposite = "\(keep.feedKey.rawValue)|\(keep.episodeKey.rawValue)"
        let dropComposite = "\(drop.feedKey.rawValue)|\(drop.episodeKey.rawValue)"
        try await syncStore.saveCloudRowMap(
            [
                keepComposite: "row-keep",
                dropComposite: "row-drop",
            ],
            userID: "u1",
            key: SyncMetaKey.favoriteCloudRows
        )

        let bridge = SyncLocalBridge(
            syncStore: syncStore,
            subscriptions: repo,
            favorites: favorites,
            history: history,
            queue: queue
        )
        try await bridge.prepareCycle(userID: "u1", since: nil)
        // Pull only returns keep; drop's cloud row is absent → mirror-delete.
        try await bridge.mergeFavorites([
            [
                SyncCloudCodec.id: "row-keep",
                SyncCloudCodec.episodeID: "ep-keep",
            ],
        ])

        let remaining = try await favorites.listFavorites()
        #expect(remaining.count == 1)
        #expect(remaining.first?.episodeKey == keep.episodeKey)
    }

    @Test func subscriptionSkipPendingTombstoneAndLastPushedUnsub() async throws {
        let store = try PersistenceStore.open(
            PersistenceStoreConfiguration(inMemory: true)
        )
        let repo = store.makeSubscriptionRepository()
        let syncStore = store.makeSyncStore()
        let favorites = store.makeFavoriteRepository()
        let history = store.makeListeningHistoryRepository()
        let queue = store.makeQueueRepository()

        let aURL = URL(string: "https://bridge-sub-a.test/feed.xml")!
        let bURL = URL(string: "https://bridge-sub-b.test/feed.xml")!
        let a = try await repo.upsertFeedAndSubscribe(url: aURL, title: "A", author: nil)
        let b = try await repo.upsertFeedAndSubscribe(url: bURL, title: "B", author: nil)
        try await syncStore.upsertPodcastMap(
            CloudPodcastMap(feedKey: a.feedKey, cloudPodcastID: "pod-a", feedURL: aURL.absoluteString)
        )
        try await syncStore.upsertPodcastMap(
            CloudPodcastMap(feedKey: b.feedKey, cloudPodcastID: "pod-b", feedURL: bURL.absoluteString)
        )
        try await syncStore.saveLastPushedSubscriptionIDs(["pod-a", "pod-b"], userID: "u1")
        try await syncStore.recordTombstone(kind: .subscription, cloudID: "pod-a", userID: "u1")

        let bridge = SyncLocalBridge(
            syncStore: syncStore,
            subscriptions: repo,
            favorites: favorites,
            history: history,
            queue: queue
        )
        try await bridge.prepareCycle(userID: "u1", since: nil)
        // Cloud still lists pod-a (tombstoned locally) and omits pod-b (last-pushed → unsub).
        try await bridge.mergeSubscriptions([
            [SyncCloudCodec.podcastID: "pod-a", SyncCloudCodec.subscribedAt: SyncCloudCodec.formatDate(Date())],
        ])

        let aSub = try await repo.fetchSubscription(feedKey: a.feedKey)
        let bSub = try await repo.fetchSubscription(feedKey: b.feedKey)
        // A stays active: pending tombstone only skips cloud re-subscribe, does not cancel.
        #expect(aSub?.status == .active)
        // B cancelled: was last-pushed but absent from cloud pull.
        #expect(bSub?.status == .cancelled)
    }
}
