import Foundation
import LarkFMCore
import SwiftData

@ModelActor
public actor FavoriteStore: FavoriteRepository {
    public func listFavorites() async throws -> [FavoriteSnapshot] {
        let descriptor = FetchDescriptor<FavoriteRecord>(
            sortBy: [SortDescriptor(\.favoritedAt, order: .reverse)]
        )
        return try modelContext.fetch(descriptor).map(makeSnapshot(from:))
    }

    public func isFavorite(feedKey: FeedKey, episodeKey: EpisodeKey) async throws -> Bool {
        try fetch(compositeKey: "\(feedKey.rawValue)|\(episodeKey.rawValue)") != nil
    }

    public func addFavorite(_ item: FavoriteSnapshot) async throws {
        if try fetch(compositeKey: item.compositeKey) != nil { return }
        modelContext.insert(
            FavoriteRecord(
                feedKey: item.feedKey.rawValue,
                episodeKey: item.episodeKey.rawValue,
                identitySourceRaw: item.episodeKey.source.rawValue,
                title: item.title,
                enclosureURL: item.enclosureURL,
                durationMs: item.durationMs,
                favoritedAt: item.favoritedAt
            )
        )
        try saveOrRollback()
    }

    public func removeFavorite(feedKey: FeedKey, episodeKey: EpisodeKey) async throws {
        let key = "\(feedKey.rawValue)|\(episodeKey.rawValue)"
        if let record = try fetch(compositeKey: key) {
            modelContext.delete(record)
            try saveOrRollback()
        }
    }

    public func removeAll(forFeedKey feedKey: FeedKey) async throws {
        let key = feedKey.rawValue
        let descriptor = FetchDescriptor<FavoriteRecord>(
            predicate: #Predicate { $0.feedKey == key }
        )
        for record in try modelContext.fetch(descriptor) {
            modelContext.delete(record)
        }
        try saveOrRollback()
    }

    private func fetch(compositeKey: String) throws -> FavoriteRecord? {
        var descriptor = FetchDescriptor<FavoriteRecord>(
            predicate: #Predicate { $0.compositeKey == compositeKey }
        )
        descriptor.fetchLimit = 1
        return try modelContext.fetch(descriptor).first
    }

    private func makeSnapshot(from record: FavoriteRecord) -> FavoriteSnapshot {
        let source = EpisodeIdentitySource(rawValue: record.identitySourceRaw) ?? .guid
        return FavoriteSnapshot(
            feedKey: FeedKey(rawValue: record.feedKey),
            episodeKey: EpisodeKey(rawValue: record.episodeKey, source: source),
            title: record.title,
            enclosureURL: record.enclosureURL,
            durationMs: record.durationMs,
            favoritedAt: record.favoritedAt
        )
    }

    private func saveOrRollback() throws {
        do {
            try modelContext.save()
        } catch {
            modelContext.rollback()
            throw PersistenceError.saveFailed(String(describing: error))
        }
    }
}
