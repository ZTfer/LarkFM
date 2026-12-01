import Foundation
import LarkFMCore

/// Applies pulled rows into local maps/repos and builds push payloads.
///
/// Aligns with Flutter `SyncService` + `sync_mappers.dart` field names and conflict rules.
public actor SyncLocalBridge: SyncLocalActions {
    private let syncStore: any SyncStore
    private let subscriptions: any SubscriptionRepository
    private let favorites: any FavoriteRepository
    private let history: any ListeningHistoryRepository
    private let queue: any QueueRepository
    private let episodeState: (any EpisodeStateRepository)?

    private var cycleUserID: String = ""
    private var pendingSubscriptionDeletes: Set<String> = []
    private var pendingFavoriteDeletes: Set<String> = []
    private var pendingQueueDeletes: Set<String> = []
    private var episodePushKeys: [String: EpisodeKey] = [:]
    private var queueCloudAddedAt: [String: Date] = [:]
    private var lastPushedSubscriptions: Set<String> = []

    public init(
        syncStore: any SyncStore,
        subscriptions: any SubscriptionRepository,
        favorites: any FavoriteRepository,
        history: any ListeningHistoryRepository,
        queue: any QueueRepository,
        episodeState: (any EpisodeStateRepository)? = nil
    ) {
        self.syncStore = syncStore
        self.subscriptions = subscriptions
        self.favorites = favorites
        self.history = history
        self.queue = queue
        self.episodeState = episodeState
    }

    // MARK: - Cycle

    public func prepareCycle(userID: String, since: Date?) async throws {
        cycleUserID = userID
        episodePushKeys.removeAll()
        queueCloudAddedAt.removeAll()
        pendingSubscriptionDeletes = Set(try await syncStore.pendingTombstones(kind: .subscription, userID: userID))
        pendingFavoriteDeletes = Set(try await syncStore.pendingTombstones(kind: .favorite, userID: userID))
        pendingQueueDeletes = Set(try await syncStore.pendingTombstones(kind: .queue, userID: userID))
        lastPushedSubscriptions = try await syncStore.lastPushedSubscriptionIDs(userID: userID)
        _ = since
    }

    // MARK: - Merge

    public func mergePodcasts(_ rows: [[String: String]]) async throws {
        var failures = 0
        for row in rows {
            do {
                try await mergeOnePodcast(row)
            } catch {
                failures += 1
            }
        }
        if failures > 0 {
            throw SyncBridgeError.mergeFailed(table: "podcasts", count: failures)
        }
    }

    public func mergeEpisodes(_ rows: [[String: String]]) async throws {
        var failures = 0
        for row in rows {
            do {
                try await mergeOneEpisode(row)
            } catch {
                failures += 1
            }
        }
        if failures > 0 {
            throw SyncBridgeError.mergeFailed(table: "episodes", count: failures)
        }
    }

    public func mergeSubscriptions(_ rows: [[String: String]]) async throws {
        var failures = 0
        var cloudIDs = Set<String>()
        for row in rows {
            let podcastID = row[SyncCloudCodec.podcastID] ?? ""
            guard !podcastID.isEmpty else { continue }
            cloudIDs.insert(podcastID)
            if pendingSubscriptionDeletes.contains(podcastID) { continue }
            do {
                guard let map = try await syncStore.fetchPodcastMap(cloudID: podcastID) else { continue }
                try await subscriptions.activateCloudSubscription(
                    feedKey: map.feedKey,
                    subscribedAt: SyncCloudCodec.parseDate(row[SyncCloudCodec.subscribedAt]) ?? Date()
                )
            } catch {
                failures += 1
            }
        }

        let localSubs = try await subscriptions.listSubscriptions(includingCancelled: false)
        for sub in localSubs {
            guard let map = try await syncStore.fetchPodcastMap(feedKey: sub.feedKey) else { continue }
            if lastPushedSubscriptions.contains(map.cloudPodcastID),
               !cloudIDs.contains(map.cloudPodcastID)
            {
                do {
                    _ = try await subscriptions.cancelSubscription(feedKey: sub.feedKey)
                } catch {
                    failures += 1
                }
            }
        }

        if failures > 0 {
            throw SyncBridgeError.mergeFailed(table: "subscriptions", count: failures)
        }
    }

    public func mergePlaybackHistory(_ rows: [[String: String]]) async throws {
        var failures = 0
        var rowMap = try await syncStore.cloudRowMap(userID: cycleUserID, key: SyncMetaKey.historyCloudRows)

        var existingByKey = Dictionary(
            try await history.syncHistory().map { ($0.compositeKey, $0.lastListenedAt) },
            uniquingKeysWith: max
        )
        for row in rows {
            do {
                let cloudRowID = row[SyncCloudCodec.id]
                let episodeCloudID = row[SyncCloudCodec.episodeID] ?? ""
                guard !episodeCloudID.isEmpty,
                      let map = try await syncStore.fetchEpisodeMap(cloudID: episodeCloudID)
                else { continue }

                let cloudTime = SyncCloudCodec.parseDate(row[SyncCloudCodec.lastUpdateTime]) ?? Date()
                let composite = map.compositeKey
                if SyncConflictPolicy.cloudContentWins(cloud: cloudTime, local: existingByKey[composite]) {
                    try await applyHistory(row: row, map: map, listenedAt: cloudTime)
                    existingByKey[composite] = cloudTime
                }
                if let cloudRowID, !cloudRowID.isEmpty {
                    rowMap[composite] = cloudRowID
                }
            } catch {
                failures += 1
            }
        }

        try await syncStore.saveCloudRowMap(rowMap, userID: cycleUserID, key: SyncMetaKey.historyCloudRows)
        if failures > 0 {
            throw SyncBridgeError.mergeFailed(table: "playback_history", count: failures)
        }
    }

    public func mergeFavorites(_ rows: [[String: String]]) async throws {
        var failures = 0
        var rowMap = try await syncStore.cloudRowMap(userID: cycleUserID, key: SyncMetaKey.favoriteCloudRows)
        let cloudRowIDs = Set(rows.compactMap { $0[SyncCloudCodec.id] }.filter { !$0.isEmpty })

        for row in rows {
            do {
                let episodeCloudID = row[SyncCloudCodec.episodeID] ?? ""
                if !episodeCloudID.isEmpty, pendingFavoriteDeletes.contains(episodeCloudID) {
                    continue
                }
                guard !episodeCloudID.isEmpty,
                      let map = try await syncStore.fetchEpisodeMap(cloudID: episodeCloudID)
                else { continue }

                let episode = try await subscriptions.episode(feedKey: map.feedKey, episodeKey: map.episodeKey)
                let already = try await favorites.isFavorite(feedKey: map.feedKey, episodeKey: map.episodeKey)
                if !already {
                    try await favorites.addFavorite(
                        FavoriteSnapshot(
                            feedKey: map.feedKey,
                            episodeKey: map.episodeKey,
                            title: episode?.title ?? row[SyncCloudCodec.title] ?? "Episode",
                            enclosureURL: episode?.enclosureURL,
                            durationMs: episode?.durationMs,
                            favoritedAt: SyncCloudCodec.parseDate(row["created_at"]) ?? Date()
                        )
                    )
                }
                if let cloudRowID = row[SyncCloudCodec.id], !cloudRowID.isEmpty {
                    rowMap[map.compositeKey] = cloudRowID
                }
            } catch {
                failures += 1
            }
        }

        // Mirror-delete: locals with known cloud row ids absent from pull were removed elsewhere.
        let locals = try await favorites.listFavorites()
        for item in locals {
            guard let cloudRowID = rowMap[item.compositeKey] else { continue }
            if !cloudRowIDs.contains(cloudRowID) {
                do {
                    try await favorites.removeFavorite(feedKey: item.feedKey, episodeKey: item.episodeKey)
                    rowMap.removeValue(forKey: item.compositeKey)
                } catch {
                    failures += 1
                }
            }
        }

        try await syncStore.saveCloudRowMap(rowMap, userID: cycleUserID, key: SyncMetaKey.favoriteCloudRows)
        if failures > 0 {
            throw SyncBridgeError.mergeFailed(table: "favorites", count: failures)
        }
    }

    public func mergeQueueItems(_ rows: [[String: String]]) async throws {
        var failures = 0
        var rowMap = try await syncStore.cloudRowMap(userID: cycleUserID, key: SyncMetaKey.queueCloudRows)
        let cloudRowIDs = Set(rows.compactMap { $0[SyncCloudCodec.id] }.filter { !$0.isEmpty })

        let sorted = rows.sorted {
            (SyncCloudCodec.parseInt($0[SyncCloudCodec.position]) ?? 0)
                < (SyncCloudCodec.parseInt($1[SyncCloudCodec.position]) ?? 0)
        }

        var localKeys = Set(try await queue.listQueue().map(\.compositeKey))
        for row in sorted {
            do {
                let episodeCloudID = row[SyncCloudCodec.episodeID] ?? ""
                if !episodeCloudID.isEmpty, pendingQueueDeletes.contains(episodeCloudID) {
                    continue
                }
                guard !episodeCloudID.isEmpty,
                      let map = try await syncStore.fetchEpisodeMap(cloudID: episodeCloudID)
                else { continue }

                queueCloudAddedAt[map.compositeKey] = SyncCloudCodec.parseDate(row[SyncCloudCodec.addedAt])
                if localKeys.contains(map.compositeKey) {
                    // Position is local-wins (Flutter `_updateQueueFromCloud`).
                    if let cloudRowID = row[SyncCloudCodec.id], !cloudRowID.isEmpty {
                        rowMap[map.compositeKey] = cloudRowID
                    }
                    continue
                }

                let episode = try await subscriptions.episode(feedKey: map.feedKey, episodeKey: map.episodeKey)
                _ = try await queue.addToEnd(
                    QueueEntrySnapshot(
                        feedKey: map.feedKey,
                        episodeKey: map.episodeKey,
                        title: episode?.title ?? row[SyncCloudCodec.title] ?? "Episode",
                        enclosureURL: episode?.enclosureURL,
                        durationMs: episode?.durationMs,
                        sortIndex: 0,
                        addedAt: queueCloudAddedAt[map.compositeKey]
                    )
                )
                localKeys.insert(map.compositeKey)
                if let cloudRowID = row[SyncCloudCodec.id], !cloudRowID.isEmpty {
                    rowMap[map.compositeKey] = cloudRowID
                }
            } catch {
                failures += 1
            }
        }

        let locals = try await queue.listQueue()
        for item in locals {
            guard let cloudRowID = rowMap[item.compositeKey] else { continue }
            if !cloudRowIDs.contains(cloudRowID) {
                do {
                    try await queue.remove(feedKey: item.feedKey, episodeKey: item.episodeKey)
                    rowMap.removeValue(forKey: item.compositeKey)
                } catch {
                    failures += 1
                }
            }
        }

        try await syncStore.saveCloudRowMap(rowMap, userID: cycleUserID, key: SyncMetaKey.queueCloudRows)
        if failures > 0 {
            throw SyncBridgeError.mergeFailed(table: "queue_items", count: failures)
        }
    }

    // MARK: - Push

    public func podcastPushRows(since: Date?) async throws -> [[String: String]] {
        let subs = try await subscriptions.listSubscriptions(includingCancelled: true)
        var rows: [[String: String]] = []
        for sub in subs {
            guard let feed = sub.feed else { continue }
            let map = try await syncStore.fetchPodcastMap(feedKey: sub.feedKey)
            let catalogID = try await syncStore.catalogID(for: sub.feedKey)
            let itunesID = map?.itunesID ?? catalogID ?? SyncConflictPolicy.syntheticItunesID(for: sub.feedKey)
            guard SyncConflictPolicy.changedSince(
                cloudID: map?.cloudPodcastID,
                updatedAt: feed.updatedAt,
                since: since
            ) else { continue }

            var row: [String: String] = [
                SyncCloudCodec.title: feed.title,
                SyncCloudCodec.itunesID: itunesID,
                SyncCloudCodec.rssURLs: SyncCloudCodec.encodeJSONArray([feed.canonicalURL.absoluteString]),
                SyncCloudCodec.lastUpdated: SyncCloudCodec.formatDate(feed.updatedAt),
                SyncCloudCodec.updatedAt: SyncCloudCodec.formatDate(feed.updatedAt),
            ]
            if let author = feed.author { row[SyncCloudCodec.author] = author }
            if let summary = feed.summary { row[SyncCloudCodec.description] = summary }
            if let artwork = feed.artworkURL { row[SyncCloudCodec.itunesArtworkURL] = artwork }
            // Flutter strips `id` before upsert (conflict on itunes_id).
            rows.append(row)
        }
        return rows
    }

    public func applyPodcastPushResults(_ results: [[String: String]]) async throws {
        for row in results {
            let cloudID = row[SyncCloudCodec.id] ?? ""
            let itunesID = row[SyncCloudCodec.itunesID] ?? ""
            guard !cloudID.isEmpty else { continue }

            let feedKey: FeedKey?
            if let fromItunes = SyncConflictPolicy.feedKey(fromSyntheticItunesID: itunesID) {
                feedKey = fromItunes
            } else if let rss = SyncCloudCodec.firstRSSURL(from: row),
                      let normalized = try? FeedURLNormalizer.normalize(rss)
            {
                feedKey = try await subscriptions.resolveFeedKey(for: normalized)
            } else if let existing = try await syncStore.fetchPodcastMap(itunesID: itunesID) {
                feedKey = existing.feedKey
            } else {
                feedKey = nil
            }
            guard let feedKey else { continue }

            let feedURL = SyncCloudCodec.firstRSSURL(from: row)
            try await syncStore.upsertPodcastMap(
                CloudPodcastMap(
                    feedKey: feedKey,
                    cloudPodcastID: cloudID,
                    feedURL: feedURL,
                    itunesID: itunesID.isEmpty ? nil : itunesID
                )
            )
        }
    }

    public func episodePushRows(since: Date?) async throws -> [[String: String]] {
        let subs = try await subscriptions.listSubscriptions(includingCancelled: true)
        var rows: [[String: String]] = []
        for sub in subs {
            guard let podcastMap = try await syncStore.fetchPodcastMap(feedKey: sub.feedKey) else { continue }
            let itunesID = podcastMap.itunesID ?? SyncConflictPolicy.syntheticItunesID(for: sub.feedKey)
            var offset = 0
            while true {
                let page = try await subscriptions.listEpisodes(feedKey: sub.feedKey, limit: 200, offset: offset)
                if page.isEmpty { break }
                for episode in page {
                    guard let guid = episode.cloudGUID else { continue }
                    let composite = "\(episode.feedKey.rawValue)|\(episode.episodeKey.rawValue)"
                    let map = try await syncStore.fetchEpisodeMap(compositeKey: composite)
                    let updatedAt = episode.contentUpdatedAt ?? episode.pubDate ?? Date.distantPast
                    guard SyncConflictPolicy.changedSince(
                        cloudID: map?.cloudEpisodeID,
                        updatedAt: updatedAt,
                        since: since
                    ) else { continue }

                    var row: [String: String] = [
                        SyncCloudCodec.title: episode.title,
                        SyncCloudCodec.guid: guid,
                        SyncCloudCodec.podcastID: podcastMap.cloudPodcastID,
                        SyncCloudCodec.podcastItunesID: itunesID,
                        SyncCloudCodec.updatedAt: SyncCloudCodec.formatDate(updatedAt),
                    ]
                    if let audio = episode.enclosureURL {
                        row[SyncCloudCodec.audioURL] = audio
                    }
                    if let summary = episode.summary { row[SyncCloudCodec.description] = summary }
                    if let pub = episode.pubDate {
                        row[SyncCloudCodec.pubDate] = SyncCloudCodec.formatDate(pub)
                    }
                    if let duration = episode.durationMs {
                        row[SyncCloudCodec.duration] = "\(duration / 1000)"
                    }
                    if let link = episode.link { row[SyncCloudCodec.link] = link }
                    episodePushKeys["\(podcastMap.cloudPodcastID)|\(guid)"] = episode.episodeKey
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
            let cloudID = row[SyncCloudCodec.id] ?? ""
            let podcastID = row[SyncCloudCodec.podcastID] ?? ""
            let guid = row[SyncCloudCodec.guid]
            guard !cloudID.isEmpty, !podcastID.isEmpty else { continue }
            guard let podcastMap = try await syncStore.fetchPodcastMap(cloudID: podcastID) else { continue }
            guard let guid, let episodeKey = episodePushKeys["\(podcastID)|\(guid)"] else { continue }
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

    public func subscriptionPushRows(since: Date?) async throws -> [[String: String]] {
        _ = since
        let subs = try await subscriptions.listSubscriptions(includingCancelled: false)
        var rows: [[String: String]] = []
        var localCloudIDs = Set<String>()
        for sub in subs {
            guard let map = try await syncStore.fetchPodcastMap(feedKey: sub.feedKey) else { continue }
            localCloudIDs.insert(map.cloudPodcastID)
            rows.append([
                SyncCloudCodec.podcastID: map.cloudPodcastID,
                SyncCloudCodec.subscribedAt: SyncCloudCodec.formatDate(sub.subscribedAt),
            ])
        }
        // Locally subscribed again wins over pending deletes (Flutter).
        let resolved = Array(localCloudIDs.intersection(pendingSubscriptionDeletes))
        if !resolved.isEmpty {
            try await syncStore.resolveTombstones(kind: .subscription, userID: cycleUserID, cloudIDs: resolved)
            pendingSubscriptionDeletes.subtract(localCloudIDs)
        }
        return rows
    }

    public func noteSubscriptionsPushed(cloudPodcastIDs: [String]) async throws {
        try await syncStore.saveLastPushedSubscriptionIDs(Set(cloudPodcastIDs), userID: cycleUserID)
        lastPushedSubscriptions = Set(cloudPodcastIDs)
    }

    public func historyPushRows(since: Date?) async throws -> [[String: String]] {
        let items = try await history.syncHistory()
        let rowMap = try await syncStore.cloudRowMap(userID: cycleUserID, key: SyncMetaKey.historyCloudRows)
        var rows: [[String: String]] = []
        for item in items {
            guard let map = try await syncStore.fetchEpisodeMap(compositeKey: item.compositeKey) else { continue }
            let cloudRowID = rowMap[item.compositeKey]
            guard SyncConflictPolicy.changedSince(
                cloudID: cloudRowID,
                updatedAt: item.lastListenedAt,
                since: since
            ) else { continue }

            let state = try await episodeState?.fetchState(feedKey: item.feedKey, episodeKey: item.episodeKey)
            var row: [String: String] = [
                SyncCloudCodec.episodeID: map.cloudEpisodeID,
                SyncCloudCodec.title: item.title,
                SyncCloudCodec.lastUpdateTime: SyncCloudCodec.formatDate(item.lastListenedAt),
                SyncCloudCodec.isDeleted: item.isDeleted ? "true" : "false",
            ]
            row[SyncCloudCodec.episodeGuid] = try await cloudGUID(feedKey: item.feedKey, episodeKey: item.episodeKey)
            if let state, !item.isDeleted {
                row[SyncCloudCodec.isPlayed] = state.isCompleted ? "true" : "false"
                row[SyncCloudCodec.lastPlayedPositionMs] = "\(state.positionMs)"
                row[SyncCloudCodec.status] = state.isCompleted ? "completed" : "playing"
                if let duration = item.durationMs, duration > 0 {
                    row[SyncCloudCodec.playProgress] = String(min(1.0, Double(state.positionMs) / Double(duration)))
                }
            }
            if let podcast = try await syncStore.fetchPodcastMap(feedKey: item.feedKey) {
                row[SyncCloudCodec.podcastItunesID] =
                    podcast.itunesID ?? SyncConflictPolicy.syntheticItunesID(for: item.feedKey)
            }
            rows.append(row)
        }
        return rows
    }

    public func applyHistoryPushResults(_ results: [[String: String]]) async throws {
        var rowMap = try await syncStore.cloudRowMap(userID: cycleUserID, key: SyncMetaKey.historyCloudRows)
        for row in results {
            let cloudRowID = row[SyncCloudCodec.id] ?? ""
            let episodeCloudID = row[SyncCloudCodec.episodeID] ?? ""
            guard !cloudRowID.isEmpty, !episodeCloudID.isEmpty,
                  let map = try await syncStore.fetchEpisodeMap(cloudID: episodeCloudID)
            else { continue }
            rowMap[map.compositeKey] = cloudRowID
        }
        try await syncStore.saveCloudRowMap(rowMap, userID: cycleUserID, key: SyncMetaKey.historyCloudRows)
    }

    public func favoritePushRows(since: Date?) async throws -> [[String: String]] {
        let items = try await favorites.listFavorites()
        let rowMap = try await syncStore.cloudRowMap(userID: cycleUserID, key: SyncMetaKey.favoriteCloudRows)
        var rows: [[String: String]] = []
        var localEpisodeCloudIDs = Set<String>()
        for item in items {
            guard let map = try await syncStore.fetchEpisodeMap(compositeKey: item.compositeKey) else { continue }
            localEpisodeCloudIDs.insert(map.cloudEpisodeID)
            let cloudRowID = rowMap[item.compositeKey]
            guard SyncConflictPolicy.changedSince(
                cloudID: cloudRowID,
                updatedAt: item.favoritedAt,
                since: since
            ) else { continue }
            var row = [SyncCloudCodec.episodeID: map.cloudEpisodeID]
            row[SyncCloudCodec.episodeGuid] = try await cloudGUID(feedKey: item.feedKey, episodeKey: item.episodeKey)
            rows.append(row)
        }
        let resolved = Array(localEpisodeCloudIDs.intersection(pendingFavoriteDeletes))
        if !resolved.isEmpty {
            try await syncStore.resolveTombstones(kind: .favorite, userID: cycleUserID, cloudIDs: resolved)
            pendingFavoriteDeletes.subtract(localEpisodeCloudIDs)
        }
        return rows
    }

    public func applyFavoritePushResults(_ results: [[String: String]]) async throws {
        var rowMap = try await syncStore.cloudRowMap(userID: cycleUserID, key: SyncMetaKey.favoriteCloudRows)
        for row in results {
            let cloudRowID = row[SyncCloudCodec.id] ?? ""
            let episodeCloudID = row[SyncCloudCodec.episodeID] ?? ""
            guard !cloudRowID.isEmpty, !episodeCloudID.isEmpty,
                  let map = try await syncStore.fetchEpisodeMap(cloudID: episodeCloudID)
            else { continue }
            rowMap[map.compositeKey] = cloudRowID
        }
        try await syncStore.saveCloudRowMap(rowMap, userID: cycleUserID, key: SyncMetaKey.favoriteCloudRows)
    }

    public func queuePushRows(since: Date?) async throws -> [[String: String]] {
        _ = since // Queue always pushes full local list (Flutter).
        let items = try await queue.listQueue()
        var rows: [[String: String]] = []
        var localEpisodeCloudIDs = Set<String>()
        for (index, item) in items.enumerated() {
            guard let map = try await syncStore.fetchEpisodeMap(compositeKey: item.compositeKey) else { continue }
            localEpisodeCloudIDs.insert(map.cloudEpisodeID)
            var row: [String: String] = [
                SyncCloudCodec.episodeID: map.cloudEpisodeID,
                SyncCloudCodec.position: "\(index)",
            ]
            row[SyncCloudCodec.episodeGuid] = try await cloudGUID(feedKey: item.feedKey, episodeKey: item.episodeKey)
            if let addedAt = item.addedAt ?? queueCloudAddedAt[item.compositeKey] {
                row[SyncCloudCodec.addedAt] = SyncCloudCodec.formatDate(addedAt)
            }
            if let podcast = try await syncStore.fetchPodcastMap(feedKey: item.feedKey) {
                row[SyncCloudCodec.podcastItunesID] =
                    podcast.itunesID ?? SyncConflictPolicy.syntheticItunesID(for: item.feedKey)
            }
            rows.append(row)
        }
        let resolved = Array(localEpisodeCloudIDs.intersection(pendingQueueDeletes))
        if !resolved.isEmpty {
            try await syncStore.resolveTombstones(kind: .queue, userID: cycleUserID, cloudIDs: resolved)
            pendingQueueDeletes.subtract(localEpisodeCloudIDs)
        }
        return rows
    }

    public func applyQueuePushResults(_ results: [[String: String]]) async throws {
        var rowMap = try await syncStore.cloudRowMap(userID: cycleUserID, key: SyncMetaKey.queueCloudRows)
        for row in results {
            let cloudRowID = row[SyncCloudCodec.id] ?? ""
            let episodeCloudID = row[SyncCloudCodec.episodeID] ?? ""
            guard !cloudRowID.isEmpty, !episodeCloudID.isEmpty,
                  let map = try await syncStore.fetchEpisodeMap(cloudID: episodeCloudID)
            else { continue }
            rowMap[map.compositeKey] = cloudRowID
        }
        try await syncStore.saveCloudRowMap(rowMap, userID: cycleUserID, key: SyncMetaKey.queueCloudRows)
    }

    // MARK: - Private merge helpers

    private func mergeOnePodcast(_ row: [String: String]) async throws {
        let cloudID = row[SyncCloudCodec.id] ?? ""
        let itunesID = row[SyncCloudCodec.itunesID]
        guard !cloudID.isEmpty else { return }

        var feedKey: FeedKey?
        if let itunesID, let mapped = try await syncStore.fetchPodcastMap(itunesID: itunesID) {
            feedKey = mapped.feedKey
        }
        if feedKey == nil, let existing = try await syncStore.fetchPodcastMap(cloudID: cloudID) {
            feedKey = existing.feedKey
        }
        if feedKey == nil, let legacyID = row["legacy_id"],
           let existing = try await syncStore.fetchPodcastMap(cloudID: legacyID) {
            feedKey = existing.feedKey
        }
        if feedKey == nil, let itunesID, let synthetic = SyncConflictPolicy.feedKey(fromSyntheticItunesID: itunesID) {
            feedKey = synthetic
        }
        if feedKey == nil, let rss = SyncCloudCodec.firstRSSURL(from: row),
           let normalized = try? FeedURLNormalizer.normalize(rss)
        {
            feedKey = FeedKey.fromNormalizedURL(normalized)
        }
        guard var feedKey else { return }

        let contentUpdated =
            SyncCloudCodec.parseDate(row[SyncCloudCodec.lastUpdated])
            ?? SyncCloudCodec.parseDate(row[SyncCloudCodec.updatedAt])
            ?? Date()

        if let rss = SyncCloudCodec.firstRSSURL(from: row), let url = URL(string: rss) {
            feedKey = try await subscriptions.upsertCatalogFeed(
                feedURL: url,
                title: row[SyncCloudCodec.title] ?? "Podcast",
                author: row[SyncCloudCodec.author],
                summary: row[SyncCloudCodec.description],
                artworkURL: row[SyncCloudCodec.itunesArtworkURL] ?? row[SyncCloudCodec.artworkURL],
                contentUpdatedAt: contentUpdated
            )
        }

        try await syncStore.upsertPodcastMap(
            CloudPodcastMap(
                feedKey: feedKey,
                cloudPodcastID: cloudID,
                feedURL: SyncCloudCodec.firstRSSURL(from: row),
                itunesID: itunesID
            )
        )
    }

    private func mergeOneEpisode(_ row: [String: String]) async throws {
        let cloudID = row[SyncCloudCodec.id] ?? ""
        let podcastID = row[SyncCloudCodec.podcastID] ?? ""
        guard !cloudID.isEmpty, !podcastID.isEmpty else { return }
        guard let podcastMap = try await syncStore.fetchPodcastMap(cloudID: podcastID) else { return }

        let contentUpdated = SyncCloudCodec.parseDate(row[SyncCloudCodec.updatedAt]) ?? Date()
        let title = row[SyncCloudCodec.title] ?? "Episode"
        let cloudGUID = row[SyncCloudCodec.guid]
        let link = row[SyncCloudCodec.link]
        let audio = row[SyncCloudCodec.audioURL] ?? row[SyncCloudCodec.enclosureURL]
        let pubDate = SyncCloudCodec.parseDate(row[SyncCloudCodec.pubDate])
        let duration: Int? = SyncCloudCodec.parseInt(row[SyncCloudCodec.duration]).flatMap { seconds in
            guard seconds >= 0, seconds <= Int.max / 1000 else { return nil }
            return seconds * 1000
        }

        if cloudGUID?.hasPrefix("legacy-redacted:") == true, let legacyID = row["legacy_id"] {
            var map = try await syncStore.fetchEpisodeMap(cloudID: cloudID)
            if map == nil { map = try await syncStore.fetchEpisodeMap(cloudID: legacyID) }
            guard let map, map.feedKey == podcastMap.feedKey else { return }
            try await syncStore.upsertEpisodeMap(CloudEpisodeMap(
                feedKey: map.feedKey, episodeKey: map.episodeKey,
                cloudEpisodeID: cloudID, cloudPodcastID: podcastID
            ))
            return
        }

        let rawLegacyKey = cloudGUID.flatMap(Self.legacyEpisodeKey)
        let guid = cloudGUID == link || cloudGUID == audio || rawLegacyKey != nil ? nil : cloudGUID
        let episodeKey: EpisodeKey
        if let rawLegacyKey,
           let local = try await subscriptions.episode(feedKey: podcastMap.feedKey, episodeKey: rawLegacyKey) {
            episodeKey = local.episodeKey
        } else if let candidate = EpisodeKey.resolve(guid: cloudGUID, link: nil, enclosureURL: nil, title: nil, pubDate: nil),
                  let local = try await subscriptions.episode(feedKey: podcastMap.feedKey, episodeKey: candidate) {
            episodeKey = local.episodeKey
            _ = try await subscriptions.upsertCatalogEpisode(
                feedKey: podcastMap.feedKey, title: title, guid: cloudGUID, link: link,
                enclosureURL: audio, pubDate: pubDate, durationMs: duration,
                summary: row[SyncCloudCodec.description], contentUpdatedAt: contentUpdated
            )
        } else {
            guard let episode = try await subscriptions.upsertCatalogEpisode(
                feedKey: podcastMap.feedKey,
                title: title,
                guid: guid,
                link: link,
                enclosureURL: audio,
                pubDate: pubDate,
                durationMs: duration,
                summary: row[SyncCloudCodec.description],
                contentUpdatedAt: contentUpdated
            ) else { return }
            episodeKey = episode.episodeKey
        }

        if rawLegacyKey != nil, let mapped = try await syncStore.fetchEpisodeMap(
            compositeKey: "\(podcastMap.feedKey.rawValue)|\(episodeKey.rawValue)"
        ), mapped.cloudEpisodeID != cloudID { return }

        try await syncStore.upsertEpisodeMap(
            CloudEpisodeMap(
                feedKey: podcastMap.feedKey,
                episodeKey: episodeKey,
                cloudEpisodeID: cloudID,
                cloudPodcastID: podcastID
            )
        )
    }

    private func applyHistory(row: [String: String], map: CloudEpisodeMap, listenedAt: Date) async throws {
        let episode = try await subscriptions.episode(feedKey: map.feedKey, episodeKey: map.episodeKey)
        let deleted = SyncCloudCodec.parseBool(row[SyncCloudCodec.isDeleted]) == true
        try await history.upsertHistory(
            ListeningHistorySnapshot(
                feedKey: map.feedKey,
                episodeKey: map.episodeKey,
                title: episode?.title ?? row[SyncCloudCodec.title] ?? "Episode",
                enclosureURL: episode?.enclosureURL,
                durationMs: episode?.durationMs,
                lastListenedAt: listenedAt,
                isDeleted: deleted
            )
        )

        if !deleted, let episodeState,
           let position = SyncCloudCodec.parseInt(row[SyncCloudCodec.lastPlayedPositionMs]) {
            let local = try await episodeState.fetchState(feedKey: map.feedKey, episodeKey: map.episodeKey)
            guard SyncConflictPolicy.cloudContentWins(cloud: listenedAt, local: local?.lastPlayedAt) else { return }
            let isPlayed = SyncCloudCodec.parseBool(row[SyncCloudCodec.isPlayed]) ?? false
            let status = row[SyncCloudCodec.status] ?? ""
            let completed = isPlayed || status == "completed"
            try await episodeState.upsertProgress(
                EpisodeStateSnapshot(
                    feedKey: map.feedKey,
                    episodeKey: map.episodeKey,
                    positionMs: position,
                    durationMs: episode?.durationMs,
                    isCompleted: completed,
                    lastPlayedAt: listenedAt,
                    title: episode?.title ?? row[SyncCloudCodec.title] ?? "",
                    enclosureURL: episode?.enclosureURL
                )
            )
        }
    }

    private func cloudGUID(feedKey: FeedKey, episodeKey: EpisodeKey) async throws -> String? {
        try await subscriptions.episode(feedKey: feedKey, episodeKey: episodeKey)?.cloudGUID
    }

    private static func legacyEpisodeKey(_ guid: String) -> EpisodeKey? {
        guard guid.hasPrefix("ek:") else { return nil }
        let raw = String(guid.dropFirst(3))
        guard raw.count == 64, raw.allSatisfy(\.isHexDigit) else { return nil }
        return EpisodeKey(rawValue: raw, source: .guid)
    }
}

public enum SyncBridgeError: Error, Sendable {
    case mergeFailed(table: String, count: Int)
}
