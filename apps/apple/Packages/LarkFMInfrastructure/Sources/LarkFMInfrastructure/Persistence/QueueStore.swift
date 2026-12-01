import Foundation
import LarkFMCore
import SwiftData

@ModelActor
public actor QueueStore: QueueRepository {
    public func listQueue() async throws -> [QueueEntrySnapshot] {
        let descriptor = FetchDescriptor<QueueEntryRecord>(
            sortBy: [SortDescriptor(\.sortIndex, order: .forward)]
        )
        return try modelContext.fetch(descriptor).map(makeSnapshot(from:))
    }

    public func playNext(_ entry: QueueEntrySnapshot) async throws -> QueueInsertResult {
        var records = try modelContext.fetch(FetchDescriptor<QueueEntryRecord>(
            sortBy: [SortDescriptor(\.sortIndex), SortDescriptor(\.compositeKey)]
        ))
        let result: QueueInsertResult
        if let index = records.firstIndex(where: { $0.compositeKey == entry.compositeKey }) {
            guard index > 0 else { return .alreadyQueued }
            let existing = records.remove(at: index)
            records.insert(existing, at: 0)
            result = .movedToFront
        } else {
            let record = makeRecord(from: entry, sortIndex: 0)
            modelContext.insert(record)
            records.insert(record, at: 0)
            result = .inserted
        }
        for (index, record) in records.enumerated() { record.sortIndex = index }
        try saveOrRollback()
        return result
    }

    public func addToEnd(_ entry: QueueEntrySnapshot) async throws -> QueueInsertResult {
        if try fetch(compositeKey: entry.compositeKey) != nil {
            return .alreadyQueued
        }
        let nextIndex = (try await listQueue().map(\.sortIndex).max() ?? -1) + 1
        modelContext.insert(makeRecord(from: entry, sortIndex: nextIndex))
        try saveOrRollback()
        return .inserted
    }

    public func remove(feedKey: FeedKey, episodeKey: EpisodeKey) async throws {
        let key = "\(feedKey.rawValue)|\(episodeKey.rawValue)"
        if let record = try fetch(compositeKey: key) {
            modelContext.delete(record)
            try saveOrRollback()
            try await normalizeSortIndices()
        }
    }

    public func move(fromOffsets: IndexSet, toOffset: Int) async throws {
        var items = try await listQueue()
        items = Self.reordered(items, fromOffsets: fromOffsets, toOffset: toOffset)
        for (index, item) in items.enumerated() {
            guard let record = try fetch(compositeKey: item.compositeKey) else { continue }
            record.sortIndex = index
        }
        try saveOrRollback()
    }

    nonisolated static func reordered(
        _ items: [QueueEntrySnapshot],
        fromOffsets: IndexSet,
        toOffset: Int
    ) -> [QueueEntrySnapshot] {
        var result = items
        let moving = fromOffsets.sorted().map { result[$0] }
        for index in fromOffsets.sorted(by: >) {
            result.remove(at: index)
        }
        var insertAt = toOffset
        for index in fromOffsets where index < toOffset {
            insertAt -= 1
        }
        insertAt = max(0, min(insertAt, result.count))
        result.insert(contentsOf: moving, at: insertAt)
        return result
    }

    public func dequeueFront() async throws -> QueueEntrySnapshot? {
        let items = try await listQueue()
        guard let first = items.first else { return nil }
        if let record = try fetch(compositeKey: first.compositeKey) {
            modelContext.delete(record)
            try saveOrRollback()
            try await normalizeSortIndices()
        }
        return first
    }

    public func removeAll(forFeedKey feedKey: FeedKey) async throws {
        let key = feedKey.rawValue
        let descriptor = FetchDescriptor<QueueEntryRecord>(
            predicate: #Predicate { $0.feedKey == key }
        )
        for record in try modelContext.fetch(descriptor) {
            modelContext.delete(record)
        }
        try saveOrRollback()
        try await normalizeSortIndices()
    }

    private func normalizeSortIndices() async throws {
        let items = try await listQueue()
        for (index, item) in items.enumerated() {
            guard let record = try fetch(compositeKey: item.compositeKey) else { continue }
            record.sortIndex = index
        }
        try saveOrRollback()
    }

    private func makeRecord(from entry: QueueEntrySnapshot, sortIndex: Int) -> QueueEntryRecord {
        QueueEntryRecord(
            feedKey: entry.feedKey.rawValue,
            episodeKey: entry.episodeKey.rawValue,
            identitySourceRaw: entry.episodeKey.source.rawValue,
            title: entry.title,
            enclosureURL: entry.enclosureURL,
            durationMs: entry.durationMs,
            sortIndex: sortIndex,
            addedAt: entry.addedAt
        )
    }

    private func fetch(compositeKey: String) throws -> QueueEntryRecord? {
        var descriptor = FetchDescriptor<QueueEntryRecord>(
            predicate: #Predicate { $0.compositeKey == compositeKey }
        )
        descriptor.fetchLimit = 1
        return try modelContext.fetch(descriptor).first
    }

    private func makeSnapshot(from record: QueueEntryRecord) -> QueueEntrySnapshot {
        let source = EpisodeIdentitySource(rawValue: record.identitySourceRaw) ?? .guid
        return QueueEntrySnapshot(
            feedKey: FeedKey(rawValue: record.feedKey),
            episodeKey: EpisodeKey(rawValue: record.episodeKey, source: source),
            title: record.title,
            enclosureURL: record.enclosureURL,
            durationMs: record.durationMs,
            sortIndex: record.sortIndex,
            addedAt: record.addedAt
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
