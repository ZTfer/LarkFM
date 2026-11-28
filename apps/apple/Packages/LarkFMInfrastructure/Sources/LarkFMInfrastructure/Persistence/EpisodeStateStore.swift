import Foundation
import LarkFMCore
import SwiftData

@ModelActor
public actor EpisodeStateStore: EpisodeStateRepository {
    public func upsertProgress(_ snapshot: EpisodeStateSnapshot) async throws {
        let key = snapshot.compositeKey
        if let existing = try fetchRecord(compositeKey: key) {
            existing.positionMs = snapshot.positionMs
            existing.durationMs = snapshot.durationMs
            existing.isCompleted = snapshot.isCompleted
            existing.lastPlayedAt = snapshot.lastPlayedAt
            existing.title = snapshot.title
            existing.enclosureURL = snapshot.enclosureURL
            existing.identitySourceRaw = snapshot.episodeKey.source.rawValue
        } else {
            let record = EpisodeStateRecord(
                feedKey: snapshot.feedKey.rawValue,
                episodeKey: snapshot.episodeKey.rawValue,
                identitySourceRaw: snapshot.episodeKey.source.rawValue,
                positionMs: snapshot.positionMs,
                durationMs: snapshot.durationMs,
                isCompleted: snapshot.isCompleted,
                lastPlayedAt: snapshot.lastPlayedAt,
                title: snapshot.title,
                enclosureURL: snapshot.enclosureURL
            )
            modelContext.insert(record)
        }

        do {
            try modelContext.save()
        } catch {
            modelContext.rollback()
            throw PersistenceError.saveFailed(String(describing: error))
        }
    }

    public func fetchState(feedKey: FeedKey, episodeKey: EpisodeKey) async throws -> EpisodeStateSnapshot? {
        let key = "\(feedKey.rawValue)|\(episodeKey.rawValue)"
        guard let record = try fetchRecord(compositeKey: key) else { return nil }
        return makeSnapshot(from: record)
    }

    public func fetchMostRecentlyPlayed() async throws -> EpisodeStateSnapshot? {
        var descriptor = FetchDescriptor<EpisodeStateRecord>(
            sortBy: [SortDescriptor(\.lastPlayedAt, order: .reverse)]
        )
        descriptor.fetchLimit = 1
        guard let record = try modelContext.fetch(descriptor).first else { return nil }
        return makeSnapshot(from: record)
    }

    public func listResumableStates(limit: Int, offset: Int) async throws -> [EpisodeStateSnapshot] {
        guard limit > 0 else { return [] }
        var descriptor = FetchDescriptor<EpisodeStateRecord>(
            predicate: #Predicate { !$0.isCompleted && $0.positionMs > 0 },
            sortBy: [SortDescriptor(\.lastPlayedAt, order: .reverse), SortDescriptor(\.compositeKey)]
        )
        descriptor.fetchLimit = limit
        descriptor.fetchOffset = offset
        return try modelContext.fetch(descriptor).map(makeSnapshot(from:))
    }

    public func markCompleted(feedKey: FeedKey, episodeKey: EpisodeKey) async throws {
        let key = "\(feedKey.rawValue)|\(episodeKey.rawValue)"
        if let existing = try fetchRecord(compositeKey: key) {
            existing.isCompleted = true
            existing.lastPlayedAt = Date()
        } else {
            modelContext.insert(
                EpisodeStateRecord(
                    feedKey: feedKey.rawValue,
                    episodeKey: episodeKey.rawValue,
                    identitySourceRaw: episodeKey.source.rawValue,
                    positionMs: 0,
                    isCompleted: true
                )
            )
        }
        try saveOrRollback()
    }

    public func markUnplayed(feedKey: FeedKey, episodeKey: EpisodeKey) async throws {
        let key = "\(feedKey.rawValue)|\(episodeKey.rawValue)"
        if let existing = try fetchRecord(compositeKey: key) {
            existing.isCompleted = false
            existing.positionMs = 0
            existing.lastPlayedAt = Date()
        } else {
            modelContext.insert(
                EpisodeStateRecord(
                    feedKey: feedKey.rawValue,
                    episodeKey: episodeKey.rawValue,
                    identitySourceRaw: episodeKey.source.rawValue,
                    positionMs: 0,
                    isCompleted: false
                )
            )
        }
        try saveOrRollback()
    }

    private func saveOrRollback() throws {
        do {
            try modelContext.save()
        } catch {
            modelContext.rollback()
            throw PersistenceError.saveFailed(String(describing: error))
        }
    }

    private func fetchRecord(compositeKey: String) throws -> EpisodeStateRecord? {
        var descriptor = FetchDescriptor<EpisodeStateRecord>(
            predicate: #Predicate { $0.compositeKey == compositeKey }
        )
        descriptor.fetchLimit = 1
        return try modelContext.fetch(descriptor).first
    }

    private func makeSnapshot(from record: EpisodeStateRecord) -> EpisodeStateSnapshot {
        let source = EpisodeIdentitySource(rawValue: record.identitySourceRaw) ?? .guid
        return EpisodeStateSnapshot(
            feedKey: FeedKey(rawValue: record.feedKey),
            episodeKey: EpisodeKey(rawValue: record.episodeKey, source: source),
            positionMs: record.positionMs,
            durationMs: record.durationMs,
            isCompleted: record.isCompleted,
            lastPlayedAt: record.lastPlayedAt,
            title: record.title,
            enclosureURL: record.enclosureURL
        )
    }
}
