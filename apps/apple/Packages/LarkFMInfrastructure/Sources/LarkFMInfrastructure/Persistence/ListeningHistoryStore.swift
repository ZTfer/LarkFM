import Foundation
import LarkFMCore
import SwiftData

@ModelActor
public actor ListeningHistoryStore: ListeningHistoryRepository {
    public func listHistory(limit: Int) async throws -> [ListeningHistorySnapshot] {
        var descriptor = FetchDescriptor<ListeningHistoryRecord>(
            predicate: #Predicate { $0.isDeleted == nil || $0.isDeleted == false },
            sortBy: [SortDescriptor(\.lastListenedAt, order: .reverse)]
        )
        descriptor.fetchLimit = limit
        return try modelContext.fetch(descriptor).map(makeSnapshot(from:))
    }

    public func historyPage(playedOnly: Bool, limit: Int, offset: Int) throws -> ListeningHistoryPage {
        guard limit > 0 else { return ListeningHistoryPage(items: [], nextOffset: nil) }
        let batchSize = 128
        var cursor = offset
        var items: [ListeningHistorySnapshot] = []
        var descriptor = FetchDescriptor<ListeningHistoryRecord>(
            predicate: #Predicate { $0.isDeleted == nil || $0.isDeleted == false },
            sortBy: [SortDescriptor(\.lastListenedAt, order: .reverse), SortDescriptor(\.compositeKey)]
        )
        descriptor.fetchLimit = batchSize
        while true {
            try Task.checkCancellation()
            descriptor.fetchOffset = cursor
            let records = try modelContext.fetch(descriptor)
            let completed: Set<String>
            if playedOnly {
                let ids = records.map(\.compositeKey)
                completed = Set(try modelContext.fetch(FetchDescriptor<EpisodeStateRecord>(
                    predicate: #Predicate { $0.isCompleted && ids.contains($0.compositeKey) }
                )).map(\.compositeKey))
            } else {
                completed = []
            }
            for record in records {
                if !playedOnly || completed.contains(record.compositeKey) {
                    // Look ahead one matching record, leaving it for the next page.
                    if items.count == limit {
                        return ListeningHistoryPage(items: items, nextOffset: cursor)
                    }
                    items.append(makeSnapshot(from: record))
                }
                cursor += 1
            }
            if records.count < batchSize {
                return ListeningHistoryPage(items: items, nextOffset: nil)
            }
        }
    }

    public func syncHistory() async throws -> [ListeningHistorySnapshot] {
        try modelContext.fetch(FetchDescriptor<ListeningHistoryRecord>()).map(makeSnapshot(from:))
    }

    public func upsertHistory(_ item: ListeningHistorySnapshot) async throws {
        if let existing = try fetch(compositeKey: item.compositeKey) {
            guard existing.lastListenedAt <= item.lastListenedAt else { return }
            existing.title = item.title
            existing.enclosureURL = item.enclosureURL
            existing.durationMs = item.durationMs
            existing.lastListenedAt = item.lastListenedAt
            existing.isDeleted = item.isDeleted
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
                    lastListenedAt: item.lastListenedAt,
                    isDeleted: item.isDeleted
                )
            )
        }
        try saveOrRollback()
    }

    public func clearHistory() async throws {
        let now = Date()
        let descriptor = FetchDescriptor<ListeningHistoryRecord>(
            predicate: #Predicate { $0.isDeleted == nil || $0.isDeleted == false }
        )
        for record in try modelContext.fetch(descriptor) {
            record.isDeleted = true
            record.lastListenedAt = max(record.lastListenedAt, now)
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
            lastListenedAt: record.lastListenedAt,
            isDeleted: record.isDeleted ?? false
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
