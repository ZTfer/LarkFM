import Foundation
import LarkFMCore
import SwiftData

@ModelActor
public actor ListeningHistoryStore: ListeningHistoryRepository {
    public func listHistory(limit: Int) async throws -> [ListeningHistorySnapshot] {
        var descriptor = FetchDescriptor<ListeningHistoryRecord>(
            sortBy: [SortDescriptor(\.lastListenedAt, order: .reverse)]
        )
        descriptor.fetchLimit = limit
        return try modelContext.fetch(descriptor).map(makeSnapshot(from:))
    }

    public func upsertHistory(_ item: ListeningHistorySnapshot) async throws {
        if let existing = try fetch(compositeKey: item.compositeKey) {
            existing.title = item.title
            existing.enclosureURL = item.enclosureURL
            existing.durationMs = item.durationMs
            existing.lastListenedAt = item.lastListenedAt
            existing.identitySourceRaw = item.episodeKey.source.rawValue
        } else {
            modelContext.insert(
                ListeningHistoryRecord(
                    feedKey: item.feedKey.rawValue,
                    episodeKey: item.episodeKey.rawValue,
                    identitySourceRaw: item.episodeKey.source.rawValue,
                    title: item.title,
                    enclosureURL: item.enclosureURL,
                    durationMs: item.durationMs,
                    lastListenedAt: item.lastListenedAt
                )
            )
        }
        try saveOrRollback()
    }

    public func clearHistory() async throws {
        let descriptor = FetchDescriptor<ListeningHistoryRecord>()
        for record in try modelContext.fetch(descriptor) {
            modelContext.delete(record)
        }
        try saveOrRollback()
    }

    public func removeAll(forFeedKey feedKey: FeedKey) async throws {
        let key = feedKey.rawValue
        let descriptor = FetchDescriptor<ListeningHistoryRecord>(
            predicate: #Predicate { $0.feedKey == key }
        )
        for record in try modelContext.fetch(descriptor) {
            modelContext.delete(record)
        }
        try saveOrRollback()
    }

    private func fetch(compositeKey: String) throws -> ListeningHistoryRecord? {
        var descriptor = FetchDescriptor<ListeningHistoryRecord>(
            predicate: #Predicate { $0.compositeKey == compositeKey }
        )
        descriptor.fetchLimit = 1
        return try modelContext.fetch(descriptor).first
    }

    private func makeSnapshot(from record: ListeningHistoryRecord) -> ListeningHistorySnapshot {
        let source = EpisodeIdentitySource(rawValue: record.identitySourceRaw) ?? .guid
        return ListeningHistorySnapshot(
            feedKey: FeedKey(rawValue: record.feedKey),
            episodeKey: EpisodeKey(rawValue: record.episodeKey, source: source),
            title: record.title,
            enclosureURL: record.enclosureURL,
            durationMs: record.durationMs,
            lastListenedAt: record.lastListenedAt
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
