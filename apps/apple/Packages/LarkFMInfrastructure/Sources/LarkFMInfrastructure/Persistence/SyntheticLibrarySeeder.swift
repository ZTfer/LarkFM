import Foundation
import LarkFMCore
import SwiftData

/// Builds a synthetic library for performance baselines (M2-07).
public enum SyntheticLibrarySeeder {
    public struct Metrics: Sendable {
        public let feedCount: Int
        public let episodesPerFeed: Int
        public let seedSeconds: Double
        public let listSubscriptionsMs: Double
        public let firstPageEpisodesMs: Double
        public let openStoreMs: Double
        public let searchTitlesMs: Double

        public init(
            feedCount: Int,
            episodesPerFeed: Int,
            seedSeconds: Double,
            listSubscriptionsMs: Double,
            firstPageEpisodesMs: Double,
            openStoreMs: Double,
            searchTitlesMs: Double = 0
        ) {
            self.feedCount = feedCount
            self.episodesPerFeed = episodesPerFeed
            self.seedSeconds = seedSeconds
            self.listSubscriptionsMs = listSubscriptionsMs
            self.firstPageEpisodesMs = firstPageEpisodesMs
            self.openStoreMs = openStoreMs
            self.searchTitlesMs = searchTitlesMs
        }
    }

    /// Seeds `feedCount` feeds × `episodesPerFeed` episodes into an open store.
    public static func seed(
        store: PersistenceStore,
        feedCount: Int,
        episodesPerFeed: Int
    ) async throws {
        let repository = store.makeSubscriptionRepository()
        for f in 0..<feedCount {
            let url = URL(string: "https://synthetic.example.com/feed/\(f).xml")!
            var episodes: [ParsedEpisode] = []
            episodes.reserveCapacity(episodesPerFeed)
            for e in 0..<episodesPerFeed {
                let guid = "synth-\(f)-\(e)"
                let key = EpisodeKey.resolve(
                    guid: guid,
                    link: nil,
                    enclosureURL: "https://cdn.synthetic.example.com/\(f)/\(e).mp3",
                    title: "Episode \(e)",
                    pubDate: Date(timeIntervalSince1970: 1_700_000_000 + Double(e))
                )!
                episodes.append(
                    ParsedEpisode(
                        episodeKey: key,
                        title: "Feed \(f) Episode \(e)",
                        guid: guid,
                        enclosureURL: "https://cdn.synthetic.example.com/\(f)/\(e).mp3",
                        pubDate: Date(timeIntervalSince1970: 1_700_000_000 + Double(e)),
                        durationMs: 3_600_000
                    )
                )
            }
            let parsed = ParsedFeed(
                title: "Synthetic Feed \(f)",
                link: url.absoluteString,
                summary: "Synthetic",
                author: "Bench",
                artworkURL: nil,
                episodes: episodes,
                skippedCount: 0
            )
            _ = try await repository.confirmSubscribe(feedURL: url, parsed: parsed)
        }
    }

    public static func measureSmallBaseline(
        feedCount: Int = 10,
        episodesPerFeed: Int = 100
    ) async throws -> Metrics {
        let openStart = Date()
        let configuration = try PersistenceStoreConfiguration.temporaryDisk()
        guard let storeURL = configuration.storeURL else {
            throw PersistenceError.storeUnavailable("missing store URL")
        }
        let store = try PersistenceStore.open(configuration)
        let openMs = Date().timeIntervalSince(openStart) * 1000

        let seedStart = Date()
        try await seed(store: store, feedCount: feedCount, episodesPerFeed: episodesPerFeed)
        let seedSeconds = Date().timeIntervalSince(seedStart)

        let reopened = try PersistenceStore.open(
            PersistenceStoreConfiguration(storeURL: storeURL, inMemory: false)
        )
        let repository = reopened.makeSubscriptionRepository()

        let listStart = Date()
        let subscriptions = try await repository.listSubscriptions(includingCancelled: false)
        let listMs = Date().timeIntervalSince(listStart) * 1000

        guard let feedKey = subscriptions.first?.feedKey else {
            throw PersistenceError.notFound
        }
        let pageStart = Date()
        _ = try await repository.listEpisodes(feedKey: feedKey, limit: 50, offset: 0)
        let pageMs = Date().timeIntervalSince(pageStart) * 1000

        let searchStart = Date()
        _ = try await repository.searchTitles(query: "Episode 1", limit: 50)
        let searchMs = Date().timeIntervalSince(searchStart) * 1000

        return Metrics(
            feedCount: feedCount,
            episodesPerFeed: episodesPerFeed,
            seedSeconds: seedSeconds,
            listSubscriptionsMs: listMs,
            firstPageEpisodesMs: pageMs,
            openStoreMs: openMs,
            searchTitlesMs: searchMs
        )
    }
}
