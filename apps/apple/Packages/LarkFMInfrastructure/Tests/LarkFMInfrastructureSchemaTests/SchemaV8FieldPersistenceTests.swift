import CoreData
import Foundation
import SwiftData
import Testing
@testable import LarkFMCore
@testable import LarkFMInfrastructure

@Suite(.serialized)
struct SchemaV8FieldPersistenceTests {
    @Test func persistedSchemaFingerprints() throws {
        // SwiftData writes these entity version hashes into the on-disk Core Data metadata.
        let expected = [
            "1.0.0": "72557bcd760c3993946962c297d601d22c664ac2a39feddd6740fdc81ca5e34c",
            "2.0.0": "9b1ca8bdfb2965f63d11eda4a673598e12f5f1815d010455cfa13c78c4c06ff3",
            "3.0.0": "effa992f7d04032935ea7be72cde33547dac3df706484ab866937241d7b10c42",
            "4.0.0": "5a385222681175c2f3e1d2d811badc9b5a013d1cca931434be1e1e89c0aa7365",
            "5.0.0": "faf8873171e980b553858617d76cf4a0f9c842a0fabbcd31036c2bde26713059",
            "5.1.0": "b6aa4915b1757bef1160638f06f104e18cbb0986b790e0647acd360b5cfd68d2",
            "6.0.0": "147cee8874f0d9b639387606fe67bb9c990c6506d301257ac88b0591b0044740",
            "7.0.0": "463b1b1155be6da09a5f31ea06aac5571cdc2d79af32471ccdd49b39775d8351",
            "8.0.0": "9fcf702a16c6cc4d7bcfb91b14553fd56ef7a0ca8c6c5d519449fb791cd3a2da",
            "9.0.0": "6df329c4e7974054e2cd7011be479c380a41ade5e16676a5ce5c442ea4139571",
            "10.0.0": "46f2b828c3762eb9139cfadc81ac8270ff1fb3daef99d463d1edeed75c539f97",
        ]
        #expect(expected.count == LarkFMMigrationPlan.schemas.count)
        for stage in LarkFMMigrationPlan.schemas {
            let configuration = try PersistenceStoreConfiguration.temporaryDisk()
            let url = try #require(configuration.storeURL)
            defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
            try SwiftDataSchemaGate.withHistoricalSchema {
                let schema = Schema(versionedSchema: stage)
                let config = ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
                _ = try ModelContainer(for: schema, configurations: [config])
            }
            let metadata = try NSPersistentStoreCoordinator.metadataForPersistentStore(
                ofType: NSSQLiteStoreType, at: url, options: nil
            )
            let hashes = try #require(metadata[NSStoreModelVersionHashesKey] as? [String: Data])
            let fingerprint = CryptoHashing.sha256Hex(
                hashes.keys.sorted().compactMap { name in hashes[name].map { name + "=" + $0.base64EncodedString() } }
                    .joined(separator: "\n")
            )
            #expect(fingerprint == expected[stage.versionIdentifier.description], "Schema \(stage.versionIdentifier) changed")
        }
    }

    @Test func v9EpisodesKeepTheirIdentityAndCanStoreArtworkAfterRefresh() async throws {
        let configuration = try PersistenceStoreConfiguration.temporaryDisk()
        let storeURL = try #require(configuration.storeURL)
        defer { try? FileManager.default.removeItem(at: storeURL.deletingLastPathComponent()) }
        let feedURL = URL(string: "https://example.test/library.xml")!
        let feedKey = FeedKey.fromNormalizedURL(feedURL)
        let episodeKey = try #require(EpisodeKey.resolve(
            guid: "original-episode", link: nil, enclosureURL: nil, title: nil, pubDate: nil
        ))
        try SwiftDataSchemaGate.withHistoricalSchema {
            let schema = Schema(versionedSchema: LarkFMSchemaV9.self)
            let config = ModelConfiguration(schema: schema, url: storeURL, cloudKitDatabase: .none)
            let context = ModelContext(try ModelContainer(for: schema, configurations: [config]))
            let feed = FeedRecord(feedKey: feedKey.rawValue, canonicalURL: feedURL.absoluteString, title: "Podcast")
            let subscription = SubscriptionRecord(feedKey: feedKey.rawValue, statusRaw: "active")
            context.insert(feed)
            context.insert(subscription)
            subscription.feed = feed
            context.insert(LarkFMSchemaV8.EpisodeRecord(
                feedKey: feedKey.rawValue, episodeKey: episodeKey.rawValue,
                identitySourceRaw: episodeKey.source.rawValue, title: "Episode", guid: "original-episode"
            ))
            try context.save()
        }

        let repository = try PersistenceStore.open(configuration).makeSubscriptionRepository()
        let before = try #require(await repository.episode(feedKey: feedKey, episodeKey: episodeKey))
        #expect(before.title == "Episode")
        #expect(before.artworkURL == nil)
        let artwork = "https://example.test/episode.png"
        let parsed = try RSSFeedParser.parse(data: Data("""
        <rss version="2.0" xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd">
          <channel><title>Podcast</title><itunes:image href="https://example.test/podcast.png"/>
            <item><guid>original-episode</guid><title>Episode</title><itunes:image href="\(artwork)"/></item>
            <item><guid>no-art</guid><title>No Art</title><itunes:image href="file:///tmp/invalid.png"/></item>
          </channel>
        </rss>
        """.utf8))
        #expect(parsed.artworkURL == "https://example.test/podcast.png")
        #expect(parsed.episodes.map(\.artworkURL) == [artwork, nil])
        _ = try await repository.applyRefresh(feedKey: feedKey, parsed: parsed, finalURL: feedURL, matching: nil)
        let reopened = try PersistenceStore.open(configuration).makeSubscriptionRepository()
        let after = try #require(await reopened.episode(feedKey: feedKey, episodeKey: episodeKey))
        #expect(after.compositeKey == before.compositeKey)
        #expect(after.artworkURL == artwork)
        let recentEpisodes = try await reopened.recentEpisodes(for: [feedKey], limitPerFeed: 3)
        #expect(recentEpisodes[feedKey]?.contains(after) == true)
    }

    @Test func v1StoreMigratesItsSubscriptionAndFeed() async throws {
        let configuration = try PersistenceStoreConfiguration.temporaryDisk()
        let storeURL = try #require(configuration.storeURL)
        defer { try? FileManager.default.removeItem(at: storeURL.deletingLastPathComponent()) }

        try SwiftDataSchemaGate.withHistoricalSchema {
            let schema = Schema(versionedSchema: LarkFMSchemaV1.self)
            let config = ModelConfiguration(schema: schema, url: storeURL, cloudKitDatabase: .none)
            let context = ModelContext(try ModelContainer(for: schema, configurations: [config]))
            let feed = LarkFMSchemaV1.FeedRecord(
                feedKey: "legacy-v1", canonicalURL: "https://example.test/v1.xml", title: "V1 Feed"
            )
            let subscription = LarkFMSchemaV1.SubscriptionRecord(feedKey: "legacy-v1", statusRaw: "active")
            context.insert(feed)
            context.insert(subscription)
            subscription.feed = feed
            try context.save()
        }

        let repository = try PersistenceStore.open(configuration).makeSubscriptionRepository()
        let subscription = try await repository.fetchSubscription(feedKey: FeedKey(rawValue: "legacy-v1"))
        #expect(subscription?.feed?.title == "V1 Feed")
        #expect(subscription?.autoDownloadEnabled == false)
        #expect(subscription?.autoDownloadLimit.rawValue == 1)
    }

    @Test func v5StoreMigratesItsQueue() async throws {
        let configuration = try PersistenceStoreConfiguration.temporaryDisk()
        let storeURL = try #require(configuration.storeURL)
        defer { try? FileManager.default.removeItem(at: storeURL.deletingLastPathComponent()) }

        try SwiftDataSchemaGate.withHistoricalSchema {
            let schema = Schema(versionedSchema: LarkFMSchemaV5.self)
            let config = ModelConfiguration(schema: schema, url: storeURL, cloudKitDatabase: .none)
            let context = ModelContext(try ModelContainer(for: schema, configurations: [config]))
            context.insert(LarkFMSchemaV5.QueueEntryRecord(
                feedKey: "legacy-v5", episodeKey: "episode", identitySourceRaw: "guid", title: "Queued", sortIndex: 0
            ))
            try context.save()
        }

        let queue = try PersistenceStore.open(configuration).makeQueueRepository()
        let items = try await queue.listQueue()
        #expect(items.first?.title == "Queued")
        #expect(items.first?.addedAt == nil)
    }

    @Test func itunesIDAndEpisodeContentUpdatedAtSurviveReopen() async throws {
        let configuration = try PersistenceStoreConfiguration.temporaryDisk()
        let storeURL = try #require(configuration.storeURL)

        let first = try PersistenceStore.open(configuration)
        let sync = first.makeSyncStore()
        let repo = first.makeSubscriptionRepository()
        let feedURL = URL(string: "https://schema-v8.test/feed.xml")!
        let feedKey = try await repo.upsertCatalogFeed(
            feedURL: feedURL,
            title: "V8 Show",
            author: nil,
            summary: nil,
            artworkURL: nil,
            contentUpdatedAt: Date(timeIntervalSince1970: 1_800_000_000)
        )
        try await sync.upsertPodcastMap(
            CloudPodcastMap(
                feedKey: feedKey,
                cloudPodcastID: "pod-v8",
                feedURL: feedURL.absoluteString,
                itunesID: "itunes-v8-42"
            )
        )
        let stamp = Date(timeIntervalSince1970: 1_800_000_100)
        _ = try await repo.upsertCatalogEpisode(
            feedKey: feedKey,
            title: "Ep V8",
            guid: "guid-v8",
            link: nil,
            enclosureURL: "https://cdn.example/v8.mp3",
            pubDate: stamp,
            durationMs: 9_000,
            summary: nil,
            contentUpdatedAt: stamp
        )

        let reopened = try PersistenceStore.open(
            PersistenceStoreConfiguration(storeURL: storeURL, inMemory: false)
        )
        let map = try await reopened.makeSyncStore().fetchPodcastMap(itunesID: "itunes-v8-42")
        #expect(map?.cloudPodcastID == "pod-v8")
        #expect(map?.itunesID == "itunes-v8-42")

        let episodes = try await reopened.makeSubscriptionRepository()
            .listEpisodes(feedKey: feedKey, limit: 5, offset: 0)
        #expect(episodes.first?.contentUpdatedAt?.timeIntervalSince1970 == 1_800_000_100)
        #expect(episodes.first?.guid == "guid-v8")
    }

    @Test func v6StoreGainsContentUpdatedAtOnOpen() throws {
        let configuration = try PersistenceStoreConfiguration.temporaryDisk()
        let storeURL = try #require(configuration.storeURL)
        try SwiftDataSchemaGate.withHistoricalSchema {
            let schema = Schema(versionedSchema: LarkFMSchemaV6.self)
            let modelConfiguration = ModelConfiguration(schema: schema, url: storeURL, cloudKitDatabase: .none)
            let container = try ModelContainer(for: schema, configurations: [modelConfiguration])
            let context = ModelContext(container)
            context.insert(
                LarkFMSchemaV6.EpisodeRecord(
                    feedKey: "feed-v6",
                    episodeKey: "ep-v6",
                    identitySourceRaw: "guid",
                    title: "Frozen title"
                )
            )
            try context.save()
        }

        let reopened = try PersistenceStore.open(
            PersistenceStoreConfiguration(storeURL: storeURL, inMemory: false)
        )
        let episodes = try ModelContext(reopened.container).fetch(FetchDescriptor<EpisodeRecord>())
        #expect(episodes.count == 1)
        #expect(episodes.first?.title == "Frozen title")
        #expect(episodes.first?.contentUpdatedAt == nil)
    }

    @Test func historicalThenCurrentSchemaKeepsCurrentModelFields() async throws {
        for index in 0..<8 {
            try SwiftDataSchemaGate.withHistoricalSchema {
                let configuration = try PersistenceStoreConfiguration.temporaryDisk()
                let url = try #require(configuration.storeURL)
                defer {
                    try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
                }
                let schema = Schema(versionedSchema: LarkFMSchemaV1.self)
                let config = ModelConfiguration(
                    schema: schema, url: url, cloudKitDatabase: .none
                )
                let container = try ModelContainer(for: schema, configurations: [config])
                let context = ModelContext(container)
                context.insert(
                    LarkFMSchemaV1.SubscriptionRecord(
                        feedKey: "gate-v1-\(index)", statusRaw: "active"
                    )
                )
                try context.save()
            }

            let store = try PersistenceStore.open(
                PersistenceStoreConfiguration(inMemory: true)
            )
            let repository = store.makeSubscriptionRepository()
            let feedURL = URL(string: "https://example.test/gate-\(index).xml")!
            let written = try await repository.upsertFeedAndSubscribe(
                url: feedURL, title: "Gate \(index)", author: nil
            )
            let listed = try await repository.listSubscriptions()
            let match = try #require(listed.first { $0.feedKey == written.feedKey })
            #expect(match.lastRefreshedAt == nil)
            #expect(match.feed?.title == "Gate \(index)")
        }
    }
}
