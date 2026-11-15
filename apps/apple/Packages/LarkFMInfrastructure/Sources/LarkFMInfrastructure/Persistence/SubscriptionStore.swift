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
        let normalized = try FeedURLNormalizer.normalize(url.absoluteString)
        let feedKey = FeedKey.fromNormalizedURL(normalized)
        let key = feedKey.rawValue

        let existingFeed = try fetchFeed(feedKey: key)
        let feed: FeedRecord
        if let existingFeed {
            existingFeed.canonicalURL = normalized.absoluteString
            existingFeed.title = title
            existingFeed.author = author
            existingFeed.updatedAt = Date()
            feed = existingFeed
        } else {
            feed = FeedRecord(
                feedKey: key,
                canonicalURL: normalized.absoluteString,
                title: title,
                author: author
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

    private func makeSnapshot(from record: SubscriptionRecord) -> SubscriptionSnapshot {
        let status = SubscriptionStatus(rawValue: record.statusRaw) ?? .active
        let feedSnapshot: FeedSnapshot?
        if let feed = record.feed, let url = URL(string: feed.canonicalURL) {
            feedSnapshot = FeedSnapshot(
                feedKey: FeedKey(rawValue: feed.feedKey),
                canonicalURL: url,
                title: feed.title,
                author: feed.author,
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
