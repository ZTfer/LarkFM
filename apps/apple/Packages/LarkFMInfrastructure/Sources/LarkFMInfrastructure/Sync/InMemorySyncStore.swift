import Foundation
import LarkFMCore

/// In-memory SyncStore for engine contract tests.
public actor InMemorySyncStore: SyncStore {
    private var podcastByFeed: [String: CloudPodcastMap] = [:]
    private var podcastByCloud: [String: CloudPodcastMap] = [:]
    private var episodeByComposite: [String: CloudEpisodeMap] = [:]
    private var episodeByCloud: [String: CloudEpisodeMap] = [:]
    private var tombstones: [(kind: SyncTombstoneKind, cloudID: String, userID: String)] = []
    private var meta: [String: [String: String]] = [:]

    public init() {}

    private var podcastByItunes: [String: CloudPodcastMap] = [:]

    public func upsertPodcastMap(_ map: CloudPodcastMap) async throws {
        podcastByFeed[map.feedKey.rawValue] = map
        podcastByCloud[map.cloudPodcastID] = map
        if let itunes = map.itunesID, !itunes.isEmpty {
            podcastByItunes[itunes] = map
        }
    }

    public func fetchPodcastMap(feedKey: FeedKey) async throws -> CloudPodcastMap? {
        podcastByFeed[feedKey.rawValue]
    }

    public func fetchPodcastMap(cloudID: String) async throws -> CloudPodcastMap? {
        podcastByCloud[cloudID]
    }

    public func fetchPodcastMap(itunesID: String) async throws -> CloudPodcastMap? {
        podcastByItunes[itunesID]
    }

    public func upsertEpisodeMap(_ map: CloudEpisodeMap) async throws {
        episodeByComposite[map.compositeKey] = map
        episodeByCloud[map.cloudEpisodeID] = map
    }

    public func fetchEpisodeMap(compositeKey: String) async throws -> CloudEpisodeMap? {
        episodeByComposite[compositeKey]
    }

    public func fetchEpisodeMap(cloudID: String) async throws -> CloudEpisodeMap? {
        episodeByCloud[cloudID]
    }

    public func recordTombstone(kind: SyncTombstoneKind, cloudID: String, userID: String) async throws {
        if !tombstones.contains(where: { $0.kind == kind && $0.cloudID == cloudID && $0.userID == userID }) {
            tombstones.append((kind, cloudID, userID))
        }
    }

    public func pendingTombstones(kind: SyncTombstoneKind, userID: String) async throws -> [String] {
        tombstones.filter { $0.kind == kind && $0.userID == userID }.map(\.cloudID)
    }

    public func resolveTombstones(kind: SyncTombstoneKind, userID: String, cloudIDs: [String]) async throws {
        let set = Set(cloudIDs)
        tombstones.removeAll { $0.kind == kind && $0.userID == userID && set.contains($0.cloudID) }
    }

    public func clearTombstones(userID: String) async throws {
        tombstones.removeAll { $0.userID == userID }
    }

    public func getMeta(userID: String, key: String) async throws -> String? {
        meta[userID]?[key]
    }

    public func setMeta(userID: String, key: String, value: String) async throws {
        var bag = meta[userID] ?? [:]
        bag[key] = value
        meta[userID] = bag
    }

    public func clearMeta(userID: String) async throws {
        meta[userID] = nil
    }
}
