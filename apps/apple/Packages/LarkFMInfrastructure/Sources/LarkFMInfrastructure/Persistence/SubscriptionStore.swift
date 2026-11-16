import Foundation
import LarkFMCore
import SwiftData

@ModelActor
public actor SubscriptionStore: SubscriptionRepository {
    public func upsertFeedAndSubscribe(
        url: URL,
        title: String,
        author: String?
    ) async throws -> SubscriptionSnapshot {
        let parsed = ParsedFeed(
            title: title,
            link: nil,
            summary: "",
            author: author,
            artworkURL: nil,
            episodes: [],
            skippedCount: 0
        )
        return try await confirmSubscribe(feedURL: url, parsed: parsed)
    }

    public func confirmSubscribe(
        feedURL: URL,
        parsed: ParsedFeed
    ) async throws -> SubscriptionSnapshot {
        let normalized = try FeedURLNormalizer.normalize(feedURL.absoluteString)
        let feedKey = FeedKey.fromNormalizedURL(normalized)
        let key = feedKey.rawValue

        let feed: FeedRecord
        if let existing = try fetchFeed(feedKey: key) {
            existing.canonicalURL = normalized.absoluteString
            existing.title = parsed.title
            existing.author = parsed.author
            existing.summary = parsed.summary.isEmpty ? nil : parsed.summary
            existing.artworkURL = parsed.artworkURL
            existing.updatedAt = Date()
            feed = existing
        } else {
            feed = FeedRecord(
                feedKey: key,
                canonicalURL: normalized.absoluteString,
                title: parsed.title,
                author: parsed.author,
                summary: parsed.summary.isEmpty ? nil : parsed.summary,
                artworkURL: parsed.artworkURL
            )
            modelContext.insert(feed)
        }

        if let subscription = try fetchSubscriptionRecord(feedKey: key) {
            subscription.statusRaw = SubscriptionStatus.active.rawValue
            subscription.feed = feed
        } else {
            let subscription = SubscriptionRecord(
                feedKey: key,
                statusRaw: SubscriptionStatus.active.rawValue,
                feed: feed
            )
            modelContext.insert(subscription)
        }

        for episode in parsed.episodes {
            let composite = "\(key)|\(episode.episodeKey.rawValue)"
            if let existing = try fetchEpisode(compositeKey: composite) {
                existing.title = episode.title
                existing.guid = episode.guid
                existing.link = episode.link
                existing.enclosureURL = episode.enclosureURL
                existing.pubDate = episode.pubDate
                existing.durationMs = episode.durationMs
                existing.summary = episode.summary
                existing.author = episode.author
                existing.identitySourceRaw = episode.episodeKey.source.rawValue
            } else {
                let record = EpisodeRecord(
                    feedKey: key,
                    episodeKey: episode.episodeKey.rawValue,
                    identitySourceRaw: episode.episodeKey.source.rawValue,
                    title: episode.title,
                    guid: episode.guid,
                    link: episode.link,
                    enclosureURL: episode.enclosureURL,
                    pubDate: episode.pubDate,
                    durationMs: episode.durationMs,
                    summary: episode.summary,
                    author: episode.author
                )
                modelContext.insert(record)
            }
        }

        do {
            try modelContext.save()
        } catch {
            modelContext.rollback()
            throw PersistenceError.saveFailed(String(describing: error))
        }

        guard let snapshot = try makeSubscriptionSnapshot(feedKey: feedKey) else {
            throw PersistenceError.notFound
        }
        return snapshot
    }

    public func fetchSubscription(feedKey: FeedKey) async throws -> SubscriptionSnapshot? {
        try makeSubscriptionSnapshot(feedKey: feedKey)
    }

    public func listSubscriptions() async throws -> [SubscriptionSnapshot] {
        let descriptor = FetchDescriptor<SubscriptionRecord>(
            sortBy: [SortDescriptor(\.subscribedAt, order: .forward)]
        )
        let records = try modelContext.fetch(descriptor)
        return records.map(makeSnapshot(from:))
    }

    public func listEpisodes(feedKey: FeedKey, limit: Int, offset: Int) async throws -> [EpisodeSnapshot] {
        var descriptor = FetchDescriptor<EpisodeRecord>(
            predicate: #Predicate { $0.feedKey == feedKey.rawValue },
            sortBy: [SortDescriptor(\.pubDate, order: .reverse)]
        )
        descriptor.fetchLimit = limit
        descriptor.fetchOffset = offset
        let records = try modelContext.fetch(descriptor)
        return records.map { record in
            let source = EpisodeIdentitySource(rawValue: record.identitySourceRaw) ?? .guid
            return EpisodeSnapshot(
                feedKey: FeedKey(rawValue: record.feedKey),
                episodeKey: EpisodeKey(rawValue: record.episodeKey, source: source),
                title: record.title,
                pubDate: record.pubDate,
                durationMs: record.durationMs,
                enclosureURL: record.enclosureURL,
                summary: record.summary
            )
        }
    }

    private func makeSubscriptionSnapshot(feedKey: FeedKey) throws -> SubscriptionSnapshot? {
        guard let record = try fetchSubscriptionRecord(feedKey: feedKey.rawValue) else {
            return nil
        }
        return makeSnapshot(from: record)
    }

    private func fetchFeed(feedKey: String) throws -> FeedRecord? {
        var descriptor = FetchDescriptor<FeedRecord>(
            predicate: #Predicate { $0.feedKey == feedKey }
        )
        descriptor.fetchLimit = 1
        return try modelContext.fetch(descriptor).first
    }

    private func fetchSubscriptionRecord(feedKey: String) throws -> SubscriptionRecord? {
        var descriptor = FetchDescriptor<SubscriptionRecord>(
            predicate: #Predicate { $0.feedKey == feedKey }
        )
        descriptor.fetchLimit = 1
        return try modelContext.fetch(descriptor).first
    }

    private func fetchEpisode(compositeKey: String) throws -> EpisodeRecord? {
        var descriptor = FetchDescriptor<EpisodeRecord>(
            predicate: #Predicate { $0.compositeKey == compositeKey }
        )
        descriptor.fetchLimit = 1
        return try modelContext.fetch(descriptor).first
    }

    private func makeSnapshot(from record: SubscriptionRecord) -> SubscriptionSnapshot {
        let status = SubscriptionStatus(rawValue: record.statusRaw) ?? .active
        let feedSnapshot: FeedSnapshot?
        if let feed = record.feed, let url = URL(string: feed.canonicalURL) {
            feedSnapshot = FeedSnapshot(
                feedKey: FeedKey(rawValue: feed.feedKey),
                canonicalURL: url,
                title: feed.title,
                author: feed.author,
                summary: feed.summary,
                artworkURL: feed.artworkURL,
                updatedAt: feed.updatedAt
            )
        } else {
            feedSnapshot = nil
        }
        return SubscriptionSnapshot(
            feedKey: FeedKey(rawValue: record.feedKey),
            status: status,
            subscribedAt: record.subscribedAt,
            feed: feedSnapshot
        )
    }
}
