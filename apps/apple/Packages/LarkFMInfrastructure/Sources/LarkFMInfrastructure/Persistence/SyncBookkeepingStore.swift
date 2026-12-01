import Foundation
import LarkFMCore
import SwiftData

@ModelActor
public actor SyncBookkeepingStore: SyncStore {
    func knownAccountIDs() throws -> Set<String> {
        let meta = try modelContext.fetch(FetchDescriptor<SyncMetaRecord>()).map(\.userID)
        let tombstones = try modelContext.fetch(FetchDescriptor<SyncTombstoneRecord>()).map(\.userID)
        return Set(meta + tombstones).subtracting(["", "local-catalog"])
    }

    public func upsertPodcastMap(_ map: CloudPodcastMap) async throws {
        let feedKey = map.feedKey.rawValue
        var descriptor = FetchDescriptor<CloudPodcastMapRecord>(
            predicate: #Predicate { $0.feedKey == feedKey }
        )
        descriptor.fetchLimit = 1
        if let existing = try modelContext.fetch(descriptor).first {
            existing.cloudPodcastID = map.cloudPodcastID
            existing.feedURL = map.feedURL
            existing.itunesID = map.itunesID
            existing.updatedAt = map.updatedAt
        } else {
            modelContext.insert(
                CloudPodcastMapRecord(
                    feedKey: map.feedKey.rawValue,
                    cloudPodcastID: map.cloudPodcastID,
                    feedURL: map.feedURL,
                    itunesID: map.itunesID,
                    updatedAt: map.updatedAt
                )
            )
        }
        try saveOrRollback()
    }

    public func fetchPodcastMap(feedKey: FeedKey) async throws -> CloudPodcastMap? {
        let key = feedKey.rawValue
        var descriptor = FetchDescriptor<CloudPodcastMapRecord>(
            predicate: #Predicate { $0.feedKey == key }
        )
        descriptor.fetchLimit = 1
        guard let record = try modelContext.fetch(descriptor).first else { return nil }
        return mapPodcast(record)
    }

    public func fetchPodcastMap(cloudID: String) async throws -> CloudPodcastMap? {
        var descriptor = FetchDescriptor<CloudPodcastMapRecord>(
            predicate: #Predicate { $0.cloudPodcastID == cloudID }
        )
        descriptor.fetchLimit = 1
        guard let record = try modelContext.fetch(descriptor).first else { return nil }
        return mapPodcast(record)
    }

    public func fetchPodcastMap(itunesID: String) async throws -> CloudPodcastMap? {
        var descriptor = FetchDescriptor<CloudPodcastMapRecord>(
            predicate: #Predicate { $0.itunesID == itunesID }
        )
        descriptor.fetchLimit = 1
        guard let record = try modelContext.fetch(descriptor).first else { return nil }
        return mapPodcast(record)
    }

    public func upsertEpisodeMap(_ map: CloudEpisodeMap) async throws {
        let composite = map.compositeKey
        var descriptor = FetchDescriptor<CloudEpisodeMapRecord>(
            predicate: #Predicate { $0.compositeKey == composite }
        )
        descriptor.fetchLimit = 1
        if let existing = try modelContext.fetch(descriptor).first {
            existing.cloudEpisodeID = map.cloudEpisodeID
            existing.cloudPodcastID = map.cloudPodcastID
            existing.updatedAt = map.updatedAt
        } else {
            modelContext.insert(
                CloudEpisodeMapRecord(
                    compositeKey: composite,
                    feedKey: map.feedKey.rawValue,
                    episodeKey: map.episodeKey.rawValue,
                    cloudEpisodeID: map.cloudEpisodeID,
                    cloudPodcastID: map.cloudPodcastID,
                    updatedAt: map.updatedAt
                )
            )
        }
        try saveOrRollback()
    }

    public func fetchEpisodeMap(compositeKey: String) async throws -> CloudEpisodeMap? {
        var descriptor = FetchDescriptor<CloudEpisodeMapRecord>(
            predicate: #Predicate { $0.compositeKey == compositeKey }
        )
        descriptor.fetchLimit = 1
        guard let record = try modelContext.fetch(descriptor).first else { return nil }
        return mapEpisode(record)
    }

    public func fetchEpisodeMap(cloudID: String) async throws -> CloudEpisodeMap? {
        var descriptor = FetchDescriptor<CloudEpisodeMapRecord>(
            predicate: #Predicate { $0.cloudEpisodeID == cloudID }
        )
        descriptor.fetchLimit = 1
        guard let record = try modelContext.fetch(descriptor).first else { return nil }
        return mapEpisode(record)
    }

    public func recordTombstone(kind: SyncTombstoneKind, cloudID: String, userID: String) async throws {
        try insertTombstoneIfNeeded(kind: kind, cloudID: cloudID, userID: userID)
        try saveOrRollback()
    }

    public func pendingTombstones(kind: SyncTombstoneKind, userID: String) async throws -> [String] {
        let kindRaw = kind.rawValue
        let descriptor = FetchDescriptor<SyncTombstoneRecord>(
            predicate: #Predicate { $0.kindRaw == kindRaw && $0.userID == userID }
        )
        return try modelContext.fetch(descriptor).map(\.cloudID)
    }

    public func resolveTombstones(kind: SyncTombstoneKind, userID: String, cloudIDs: [String]) async throws {
        let kindRaw = kind.rawValue
        for cloudID in cloudIDs {
            let descriptor = FetchDescriptor<SyncTombstoneRecord>(
                predicate: #Predicate {
                    $0.kindRaw == kindRaw && $0.cloudID == cloudID && $0.userID == userID
                }
            )
            for record in try modelContext.fetch(descriptor) {
                modelContext.delete(record)
            }
        }
        try saveOrRollback()
    }

    public func clearTombstones(userID: String) async throws {
        let descriptor = FetchDescriptor<SyncTombstoneRecord>(
            predicate: #Predicate { $0.userID == userID }
        )
        for record in try modelContext.fetch(descriptor) {
            modelContext.delete(record)
        }
        try saveOrRollback()
    }

    public func getMeta(userID: String, key: String) async throws -> String? {
        var descriptor = FetchDescriptor<SyncMetaRecord>(
            predicate: #Predicate { $0.userID == userID && $0.key == key }
        )
        descriptor.fetchLimit = 1
        return try modelContext.fetch(descriptor).first?.value
    }

    public func setMeta(userID: String, key: String, value: String) async throws {
        var descriptor = FetchDescriptor<SyncMetaRecord>(
            predicate: #Predicate { $0.userID == userID && $0.key == key }
        )
        descriptor.fetchLimit = 1
        if let existing = try modelContext.fetch(descriptor).first {
            existing.value = value
        } else {
            modelContext.insert(SyncMetaRecord(userID: userID, key: key, value: value))
        }
        try saveOrRollback()
    }

    public func clearMeta(userID: String) async throws {
        let descriptor = FetchDescriptor<SyncMetaRecord>(
            predicate: #Predicate { $0.userID == userID }
        )
        for record in try modelContext.fetch(descriptor) {
            modelContext.delete(record)
        }
        try saveOrRollback()
    }

    private func mapPodcast(_ record: CloudPodcastMapRecord) -> CloudPodcastMap {
        CloudPodcastMap(
            feedKey: FeedKey(rawValue: record.feedKey),
            cloudPodcastID: record.cloudPodcastID,
            feedURL: record.feedURL,
            itunesID: record.itunesID,
            updatedAt: record.updatedAt
        )
    }

    private func mapEpisode(_ record: CloudEpisodeMapRecord) -> CloudEpisodeMap {
        CloudEpisodeMap(
            feedKey: FeedKey(rawValue: record.feedKey),
            episodeKey: EpisodeKey(rawValue: record.episodeKey, source: .guid),
            cloudEpisodeID: record.cloudEpisodeID,
            cloudPodcastID: record.cloudPodcastID,
            updatedAt: record.updatedAt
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

extension ModelActor {
    func insertTombstoneIfNeeded(kind: SyncTombstoneKind, cloudID: String, userID: String) throws {
        let kindRaw = kind.rawValue
        var descriptor = FetchDescriptor<SyncTombstoneRecord>(
            predicate: #Predicate {
                $0.kindRaw == kindRaw && $0.cloudID == cloudID && $0.userID == userID
            }
        )
        descriptor.fetchLimit = 1
        guard try modelContext.fetch(descriptor).isEmpty else { return }
        modelContext.insert(SyncTombstoneRecord(kindRaw: kindRaw, cloudID: cloudID, userID: userID))
    }
}
