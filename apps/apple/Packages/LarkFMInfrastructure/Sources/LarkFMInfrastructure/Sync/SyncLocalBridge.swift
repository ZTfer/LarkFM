import Foundation
import LarkFMCore

/// Applies pulled rows into local maps/repos and builds push payloads.
public actor SyncLocalBridge: SyncLocalActions {
    private let syncStore: any SyncStore
    private let subscriptions: any SubscriptionRepository
    private let favorites: any FavoriteRepository
    private let history: any ListeningHistoryRepository
    private let queue: any QueueRepository

    public init(
        syncStore: any SyncStore,
        subscriptions: any SubscriptionRepository,
        favorites: any FavoriteRepository,
        history: any ListeningHistoryRepository,
        queue: any QueueRepository
    ) {
        self.syncStore = syncStore
        self.subscriptions = subscriptions
        self.favorites = favorites
        self.history = history
        self.queue = queue
    }

    // MARK: - Merge

    public func mergePodcasts(_ rows: [[String: String]]) async throws {
        for row in rows {
            let cloudID = row["id"] ?? ""
            let feedURL = row["feed_url"] ?? ""
            guard !cloudID.isEmpty, !feedURL.isEmpty else { continue }
            guard let normalized = try? FeedURLNormalizer.normalize(feedURL) else { continue }
            let feedKey = FeedKey.fromNormalizedURL(normalized)
            try await syncStore.upsertPodcastMap(
                CloudPodcastMap(
                    feedKey: feedKey,
                    cloudPodcastID: cloudID,
                    feedURL: normalized.absoluteString
                )
            )
        }
    }

    public func mergeEpisodes(_ rows: [[String: String]]) async throws {
        for row in rows {
            let cloudID = row["id"] ?? ""
            let podcastID = row["podcast_id"] ?? ""
            let guid = row["guid"]
            guard !cloudID.isEmpty, !podcastID.isEmpty else { continue }
            guard let podcastMap = try await syncStore.fetchPodcastMap(cloudID: podcastID) else { continue }
            guard let episodeKey = EpisodeKey.resolve(
                guid: guid,
                link: row["link"],
                enclosureURL: row["enclosure_url"] ?? row["audio_url"],
                title: row["title"],
                pubDate: Self.parseDate(row["pub_date"] ?? row["published_at"])
            ) else { continue }
            try await syncStore.upsertEpisodeMap(
                CloudEpisodeMap(
                    feedKey: podcastMap.feedKey,
                    episodeKey: episodeKey,
                    cloudEpisodeID: cloudID,
                    cloudPodcastID: podcastID
                )
            )
        }
    }

    public func mergeSubscriptions(_ rows: [[String: String]]) async throws {
        for row in rows {
            let podcastID = row["podcast_id"] ?? ""
            guard !podcastID.isEmpty else { continue }
            guard let map = try await syncStore.fetchPodcastMap(cloudID: podcastID) else { continue }
            if let existing = try await subscriptions.fetchSubscription(feedKey: map.feedKey),
               existing.status == .cancelled {
                _ = try await subscriptions.resubscribe(feedKey: map.feedKey)
            }
        }
    }

    public func mergePlaybackHistory(_ rows: [[String: String]]) async throws {
        for row in rows {
            let episodeCloudID = row["episode_id"] ?? ""
            guard !episodeCloudID.isEmpty,
                  let map = try await syncStore.fetchEpisodeMap(cloudID: episodeCloudID)
            else { continue }
            let episode = try await resolveEpisode(feedKey: map.feedKey, episodeKey: map.episodeKey)
            let listened = Self.parseDate(row["last_update_time"] ?? row["updated_at"]) ?? Date()
            try await history.upsertHistory(
                ListeningHistorySnapshot(
                    feedKey: map.feedKey,
                    episodeKey: map.episodeKey,
                    title: episode?.title ?? row["title"] ?? "Episode",
                    enclosureURL: episode?.enclosureURL,
                    durationMs: episode?.durationMs,
                    lastListenedAt: listened
                )
            )
        }
    }

    public func mergeFavorites(_ rows: [[String: String]]) async throws {
        for row in rows {
            let episodeCloudID = row["episode_id"] ?? ""
            guard !episodeCloudID.isEmpty,
                  let map = try await syncStore.fetchEpisodeMap(cloudID: episodeCloudID)
            else { continue }
            let episode = try await resolveEpisode(feedKey: map.feedKey, episodeKey: map.episodeKey)
            try await favorites.addFavorite(
                FavoriteSnapshot(
                    feedKey: map.feedKey,
                    episodeKey: map.episodeKey,
                    title: episode?.title ?? row["title"] ?? "Episode",
                    enclosureURL: episode?.enclosureURL,
                    durationMs: episode?.durationMs,
                    favoritedAt: Self.parseDate(row["created_at"]) ?? Date()
                )
            )
        }
    }

    public func mergeQueueItems(_ rows: [[String: String]]) async throws {
        let sorted = rows.sorted {
            (Int($0["position"] ?? $0["sort_index"] ?? "0") ?? 0)
                < (Int($1["position"] ?? $1["sort_index"] ?? "0") ?? 0)
        }
        for row in sorted {
            let episodeCloudID = row["episode_id"] ?? ""
            guard !episodeCloudID.isEmpty,
                  let map = try await syncStore.fetchEpisodeMap(cloudID: episodeCloudID)
            else { continue }
            let episode = try await resolveEpisode(feedKey: map.feedKey, episodeKey: map.episodeKey)
            _ = try await queue.addToEnd(
                QueueEntrySnapshot(
                    feedKey: map.feedKey,
                    episodeKey: map.episodeKey,
                    title: episode?.title ?? row["title"] ?? "Episode",
                    enclosureURL: episode?.enclosureURL,
                    durationMs: episode?.durationMs,
                    sortIndex: 0
                )
            )
        }
    }

    // MARK: - Push builders

    public func podcastPushRows() async throws -> [[String: String]] {
        let subs = try await subscriptions.listSubscriptions(includingCancelled: false)
        var rows: [[String: String]] = []
        for sub in subs {
            guard let feed = sub.feed else { continue }
            let itunesID = "fk:\(sub.feedKey.rawValue)"
            var row: [String: String] = [
                "itunes_id": itunesID,
                "title": feed.title,
                "feed_url": feed.canonicalURL.absoluteString,
            ]
            if let author = feed.author { row["author"] = author }
            if let artwork = feed.artworkURL { row["artwork_url"] = artwork }
            if let map = try await syncStore.fetchPodcastMap(feedKey: sub.feedKey) {
                row["id"] = map.cloudPodcastID
            }
            rows.append(row)
        }
        return rows
    }

    public func applyPodcastPushResults(_ results: [[String: String]]) async throws {
        for row in results {
            let cloudID = row["id"] ?? ""
            let feedURL = row["feed_url"] ?? ""
            let itunesID = row["itunes_id"] ?? ""
            guard !cloudID.isEmpty else { continue }
            let feedKey: FeedKey?
            if feedURL.isEmpty == false, let normalized = try? FeedURLNormalizer.normalize(feedURL) {
                feedKey = FeedKey.fromNormalizedURL(normalized)
            } else if itunesID.hasPrefix("fk:") {
                feedKey = FeedKey(rawValue: String(itunesID.dropFirst(3)))
            } else {
                feedKey = nil
            }
            guard let feedKey else { continue }
            try await syncStore.upsertPodcastMap(
                CloudPodcastMap(feedKey: feedKey, cloudPodcastID: cloudID, feedURL: feedURL.isEmpty ? nil : feedURL)
            )
        }
    }

    public func episodePushRows() async throws -> [[String: String]] {
        let subs = try await subscriptions.listSubscriptions(includingCancelled: true)
        var rows: [[String: String]] = []
        for sub in subs {
            guard let podcastMap = try await syncStore.fetchPodcastMap(feedKey: sub.feedKey) else { continue }
            var offset = 0
            while true {
                let page = try await subscriptions.listEpisodes(feedKey: sub.feedKey, limit: 200, offset: offset)
                if page.isEmpty { break }
                for episode in page {
                    guard let guid = Self.guidHint(for: episode) else { continue }
                    var row: [String: String] = [
                        "guid": guid,
                        "podcast_id": podcastMap.cloudPodcastID,
                        "title": episode.title,
                    ]
                    if let enclosure = episode.enclosureURL { row["enclosure_url"] = enclosure }
                    if let pub = episode.pubDate { row["pub_date"] = Self.formatDate(pub) }
                    if let duration = episode.durationMs { row["duration_ms"] = "\(duration)" }
                    let composite = "\(episode.feedKey.rawValue)|\(episode.episodeKey.rawValue)"
                    if let map = try await syncStore.fetchEpisodeMap(compositeKey: composite) {
                        row["id"] = map.cloudEpisodeID
                    }
                    rows.append(row)
                }
                offset += page.count
                if page.count < 200 { break }
            }
        }
        return rows
    }

    public func applyEpisodePushResults(_ results: [[String: String]]) async throws {
        for row in results {
            let cloudID = row["id"] ?? ""
            let podcastID = row["podcast_id"] ?? ""
            let guid = row["guid"]
            guard !cloudID.isEmpty, !podcastID.isEmpty else { continue }
            guard let podcastMap = try await syncStore.fetchPodcastMap(cloudID: podcastID) else { continue }
            guard let episodeKey = EpisodeKey.resolve(
                guid: guid,
                link: row["link"],
                enclosureURL: row["enclosure_url"],
                title: row["title"],
                pubDate: Self.parseDate(row["pub_date"])
            ) else { continue }
            try await syncStore.upsertEpisodeMap(
                CloudEpisodeMap(
                    feedKey: podcastMap.feedKey,
                    episodeKey: episodeKey,
                    cloudEpisodeID: cloudID,
                    cloudPodcastID: podcastID
                )
            )
        }
    }

    public func subscriptionPushRows() async throws -> [[String: String]] {
        let subs = try await subscriptions.listSubscriptions(includingCancelled: false)
        var rows: [[String: String]] = []
        for sub in subs {
            guard let map = try await syncStore.fetchPodcastMap(feedKey: sub.feedKey) else { continue }
            rows.append([
                "podcast_id": map.cloudPodcastID,
                "subscribed_at": Self.formatDate(sub.subscribedAt),
            ])
        }
        return rows
    }

    public func historyPushRows() async throws -> [[String: String]] {
        let items = try await history.listHistory(limit: 500)
        var rows: [[String: String]] = []
        for item in items {
            guard let map = try await syncStore.fetchEpisodeMap(compositeKey: item.compositeKey) else { continue }
            rows.append([
                "episode_id": map.cloudEpisodeID,
                "last_update_time": Self.formatDate(item.lastListenedAt),
            ])
        }
        return rows
    }

    public func favoritePushRows() async throws -> [[String: String]] {
        let items = try await favorites.listFavorites()
        var rows: [[String: String]] = []
        for item in items {
            guard let map = try await syncStore.fetchEpisodeMap(compositeKey: item.compositeKey) else { continue }
            rows.append([
                "episode_id": map.cloudEpisodeID,
                "created_at": Self.formatDate(item.favoritedAt),
            ])
        }
        return rows
    }

    public func queuePushRows() async throws -> [[String: String]] {
        let items = try await queue.listQueue()
        var rows: [[String: String]] = []
        for (index, item) in items.enumerated() {
            guard let map = try await syncStore.fetchEpisodeMap(compositeKey: item.compositeKey) else { continue }
            rows.append([
                "episode_id": map.cloudEpisodeID,
                "position": "\(index)",
            ])
        }
        return rows
    }

    // MARK: - Helpers

    private func resolveEpisode(feedKey: FeedKey, episodeKey: EpisodeKey) async throws -> EpisodeSnapshot? {
        let page = try await subscriptions.listEpisodes(feedKey: feedKey, limit: 500, offset: 0)
        return page.first { $0.episodeKey == episodeKey }
    }

    /// Prefer a stable guid-like string for cloud upsert conflict `guid,podcast_id`.
    private static func guidHint(for episode: EpisodeSnapshot) -> String? {
        if episode.episodeKey.source == .guid {
            // Material was hashed; still push a deterministic guid token.
            return "ek:\(episode.episodeKey.rawValue)"
        }
        if let enclosure = episode.enclosureURL, !enclosure.isEmpty {
            return enclosure
        }
        return "ek:\(episode.episodeKey.rawValue)"
    }

    private static func parseDate(_ raw: String?) -> Date? {
        guard let raw, !raw.isEmpty else { return nil }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = fractional.date(from: raw) { return d }
        return ISO8601DateFormatter().date(from: raw)
    }

    private static func formatDate(_ date: Date) -> String {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.string(from: date)
    }
}
