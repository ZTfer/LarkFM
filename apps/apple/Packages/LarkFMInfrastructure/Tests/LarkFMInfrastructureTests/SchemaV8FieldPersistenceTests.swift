import Foundation
import SwiftData
import Testing
@testable import LarkFMCore
@testable import LarkFMInfrastructure

struct SchemaV8FieldPersistenceTests {
    @Test func migrationPlanSchemasHaveDistinctModelSets() {
        let signatures = LarkFMMigrationPlan.schemas.map { schema in
            schema.models.map { String(reflecting: $0) }.sorted().joined(separator: "|")
        }
        #expect(Set(signatures).count == signatures.count)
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

        let reopened = try PersistenceStore.open(
            PersistenceStoreConfiguration(storeURL: storeURL, inMemory: false)
        )
        let episodes = try ModelContext(reopened.container).fetch(FetchDescriptor<EpisodeRecord>())
        #expect(episodes.count == 1)
        #expect(episodes.first?.title == "Frozen title")
        #expect(episodes.first?.contentUpdatedAt == nil)
    }
}
