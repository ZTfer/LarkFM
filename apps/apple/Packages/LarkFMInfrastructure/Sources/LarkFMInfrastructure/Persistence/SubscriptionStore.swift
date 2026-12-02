import Foundation
import LarkFMCore
import SwiftData

@ModelActor
public actor SubscriptionStore: SubscriptionRepository {
    init(modelContainer: ModelContainer, modelExecutor: DefaultSerialModelExecutor) {
        self.modelContainer = modelContainer
        self.modelExecutor = modelExecutor
    }

    public func upsertFeedAndSubscribe(
        url: URL,
        title: String,
        author: String?
    ) async throws -> SubscriptionSnapshot {
        let parsed = ParsedFeed(
            title: title,
            link: nil,
            summary: "",
            author: author,
            artworkURL: nil,
            episodes: [],
            skippedCount: 0
        )
        return try await confirmSubscribe(feedURL: url, parsed: parsed)
    }

    public func resolveFeedKey(for url: URL) async throws -> FeedKey {
        try resolveFeedKeyForNormalizedURL(FeedURLNormalizer.normalize(url.absoluteString))
    }

    private func resolveFeedKeyForNormalizedURL(_ normalized: URL) throws -> FeedKey {
        if let alias = try fetchAlias(aliasURL: normalized.absoluteString) {
            return FeedKey(rawValue: alias.feedKey)
        }
        return FeedKey.fromNormalizedURL(normalized)
    }

    public func confirmSubscribe(
        feedURL: URL,
        parsed: ParsedFeed
    ) async throws -> SubscriptionSnapshot {
        try await confirmSubscribeWithResult(feedURL: feedURL, parsed: parsed).subscription
    }

    public func confirmSubscribeWithResult(
        feedURL: URL,
        parsed: ParsedFeed,
        aliasURL: URL? = nil
    ) async throws -> (subscription: SubscriptionSnapshot, isNew: Bool) {
        let normalized = try FeedURLNormalizer.normalize(feedURL.absoluteString)
        let alias = try aliasURL.map { try FeedURLNormalizer.normalize($0.absoluteString) }
        let aliasedKey = try alias.flatMap { try fetchAlias(aliasURL: $0.absoluteString)?.feedKey }
        let key = try aliasedKey ?? resolveFeedKeyForNormalizedURL(normalized).rawValue
        let feedKey = FeedKey(rawValue: key)
        let previous = try fetchSubscriptionRecord(feedKey: key)
        var committed = false
        defer { if !committed { modelContext.rollback() } }

        try ensureAlias(aliasURL: normalized.absoluteString, feedKey: key)
        if let alias { try ensureAlias(aliasURL: alias.absoluteString, feedKey: key) }

        let feed: FeedRecord
        if let existing = try fetchFeed(feedKey: key) {
            existing.canonicalURL = normalized.absoluteString
            existing.title = parsed.title
            existing.author = parsed.author
            existing.summary = parsed.summary.isEmpty ? nil : parsed.summary
            existing.artworkURL = parsed.artworkURL
            existing.updatedAt = Date()
            feed = existing
        } else {
            feed = FeedRecord(
                feedKey: key,
                canonicalURL: normalized.absoluteString,
                title: parsed.title,
                author: parsed.author,
                summary: parsed.summary.isEmpty ? nil : parsed.summary,
                artworkURL: parsed.artworkURL
            )
            modelContext.insert(feed)
        }

        if let subscription = previous {
            subscription.statusRaw = SubscriptionStatus.active.rawValue
            subscription.feed = feed
        } else {
            let subscription = SubscriptionRecord(
                feedKey: key,
                statusRaw: SubscriptionStatus.active.rawValue,
                autoDownloadEnabled: AutoDownloadSettings.enabled(),
                autoDownloadLimit: AutoDownloadSettings.limit().rawValue
            )
            modelContext.insert(subscription)
            subscription.feed = feed
        }

        try upsertEpisodes(feedKey: key, episodes: parsed.episodes)
        try saveOrRollback()
        committed = true

        guard let snapshot = try makeSubscriptionSnapshot(feedKey: feedKey) else {
            throw PersistenceError.notFound
        }
        return (snapshot, previous == nil)
    }

    public func upsertCatalogFeed(
        feedURL: URL,
        title: String,
        author: String?,
        summary: String?,
        artworkURL: String?,
        contentUpdatedAt: Date
    ) async throws -> FeedKey {
        let normalized = try FeedURLNormalizer.normalize(feedURL.absoluteString)
        let feedKey = try await resolveFeedKey(for: normalized)
        let key = feedKey.rawValue
        try ensureAlias(aliasURL: normalized.absoluteString, feedKey: key)

        if let existing = try fetchFeed(feedKey: key) {
            if SyncConflictPolicy.cloudContentWins(cloud: contentUpdatedAt, local: existing.updatedAt) {
                existing.canonicalURL = normalized.absoluteString
                existing.title = title
                existing.author = author
                existing.summary = summary
                existing.artworkURL = artworkURL
                existing.updatedAt = contentUpdatedAt
            }
        } else {
            modelContext.insert(
                FeedRecord(
                    feedKey: key,
                    canonicalURL: normalized.absoluteString,
                    title: title,
                    author: author,
                    summary: summary,
                    artworkURL: artworkURL,
                    updatedAt: contentUpdatedAt
                )
            )
        }
        try saveOrRollback()
        return feedKey
    }

    @discardableResult
    public func upsertCatalogEpisode(
        feedKey: FeedKey,
        title: String,
        guid: String?,
        link: String?,
        enclosureURL: String?,
        pubDate: Date?,
        durationMs: Int?,
        summary: String?,
        contentUpdatedAt: Date
    ) async throws -> EpisodeSnapshot? {
        guard try fetchFeed(feedKey: feedKey.rawValue) != nil else { return nil }
        guard let episodeKey = EpisodeKey.resolve(
            guid: guid,
            link: link,
            enclosureURL: enclosureURL,
            title: title,
            pubDate: pubDate
        ) else { return nil }

        let composite = "\(feedKey.rawValue)|\(episodeKey.rawValue)"
        if let existing = try fetchEpisode(compositeKey: composite) {
            if SyncConflictPolicy.cloudContentWins(cloud: contentUpdatedAt, local: existing.contentUpdatedAt) {
                existing.title = title
                existing.guid = guid ?? existing.guid
                existing.link = link ?? existing.link
                existing.enclosureURL = enclosureURL ?? existing.enclosureURL
                existing.pubDate = pubDate ?? existing.pubDate
                existing.durationMs = durationMs ?? existing.durationMs
                existing.summary = summary ?? existing.summary
                existing.contentUpdatedAt = contentUpdatedAt
                try saveOrRollback()
            }
            return makeEpisodeSnapshot(from: existing)
        }

        let record = EpisodeRecord(
            feedKey: feedKey.rawValue,
            episodeKey: episodeKey.rawValue,
            identitySourceRaw: episodeKey.source.rawValue,
            title: title,
            guid: guid,
            link: link,
            enclosureURL: enclosureURL,
            pubDate: pubDate,
            durationMs: durationMs,
            summary: summary,
            contentUpdatedAt: contentUpdatedAt
        )
        modelContext.insert(record)
        try saveOrRollback()
        return makeEpisodeSnapshot(from: record)
    }

    public func applyRefresh(
        feedKey: FeedKey,
        parsed: ParsedFeed,
        finalURL: URL?,
        matching expected: SubscriptionSnapshot?
    ) async throws -> RefreshApplyResult {
        let (subscription, feed) = try refreshTarget(feedKey: feedKey, matching: expected)
        let key = feedKey.rawValue
        let finalNormalized = try finalURL.map { try FeedURLNormalizer.normalize($0.absoluteString) }
        do {
            let previousURL = feed.canonicalURL
            if let finalNormalized {
                try ensureAlias(aliasURL: finalNormalized.absoluteString, feedKey: key)
                if finalNormalized.absoluteString != feed.canonicalURL {
                    try ensureAlias(aliasURL: feed.canonicalURL, feedKey: key)
                    feed.canonicalURL = finalNormalized.absoluteString
                }
            }

            let upsert = try upsertEpisodes(feedKey: key, episodes: parsed.episodes)
            let checkedAt = Date()
            let summary = parsed.summary.isEmpty ? nil : parsed.summary
            if previousURL != feed.canonicalURL || feed.title != parsed.title
                || feed.author != parsed.author || feed.summary != summary || feed.artworkURL != parsed.artworkURL
            {
                feed.title = parsed.title
                feed.author = parsed.author
                feed.summary = summary
                feed.artworkURL = parsed.artworkURL
                feed.updatedAt = checkedAt
            }
            subscription.lastRefreshedAt = checkedAt
            subscription.lastRefreshError = nil
            try Task.checkCancellation()
            try saveOrRollback()
            return RefreshApplyResult(
                subscription: makeSnapshot(from: subscription), newlyInsertedEpisodes: upsert.inserted,
                hasDeferredIdentityUpgrades: upsert.hasDeferredIdentityUpgrades
            )
        } catch {
            modelContext.rollback()
            throw error
        }
    }

    public func markRefreshNotModified(matching expected: SubscriptionSnapshot) async throws -> SubscriptionSnapshot {
        let (subscription, _) = try refreshTarget(feedKey: expected.feedKey, matching: expected)
        subscription.lastRefreshedAt = Date()
        subscription.lastRefreshError = nil
        try saveOrRollback()
        return makeSnapshot(from: subscription)
    }

    public func markRefreshFailure(matching expected: SubscriptionSnapshot, message: String) async throws {
        let (subscription, _) = try refreshTarget(feedKey: expected.feedKey, matching: expected)
        subscription.lastRefreshError = message
        try saveOrRollback()
    }

    private func refreshTarget(
        feedKey: FeedKey, matching expected: SubscriptionSnapshot?
    ) throws -> (SubscriptionRecord, FeedRecord) {
        try Task.checkCancellation()
        guard let subscription = try fetchSubscriptionRecord(feedKey: feedKey.rawValue),
              let feed = subscription.feed else { throw PersistenceError.notFound }
        guard subscription.statusRaw == SubscriptionStatus.active.rawValue else { throw CancellationError() }
        if let expected {
            guard expected.feedKey == feedKey,
                  expected.subscribedAt == subscription.subscribedAt,
                  expected.lastRefreshedAt == subscription.lastRefreshedAt,
                  expected.feed?.canonicalURL.absoluteString == feed.canonicalURL,
                  expected.feed?.updatedAt == feed.updatedAt else { throw CancellationError() }
        }
        return (subscription, feed)
    }

    public func cancelSubscription(feedKey: FeedKey) async throws -> SubscriptionSnapshot {
        guard let subscription = try fetchSubscriptionRecord(feedKey: feedKey.rawValue) else {
            throw PersistenceError.notFound
        }
        subscription.statusRaw = SubscriptionStatus.cancelled.rawValue
        try saveOrRollback()
        guard let snapshot = try makeSubscriptionSnapshot(feedKey: feedKey) else {
            throw PersistenceError.notFound
        }
        return snapshot
    }

    public func resubscribe(feedKey: FeedKey) async throws -> SubscriptionSnapshot {
        guard let subscription = try fetchSubscriptionRecord(feedKey: feedKey.rawValue) else {
            throw PersistenceError.notFound
        }
        if subscription.statusRaw == SubscriptionStatus.cancelled.rawValue {
            subscription.subscribedAt = Date()
            subscription.lastRefreshedAt = nil
            subscription.lastRefreshError = nil
        }
        subscription.statusRaw = SubscriptionStatus.active.rawValue
        try saveOrRollback()
        guard let snapshot = try makeSubscriptionSnapshot(feedKey: feedKey) else {
            throw PersistenceError.notFound
        }
        return snapshot
    }

    public func activateCloudSubscription(feedKey: FeedKey, subscribedAt: Date) async throws {
        let key = feedKey.rawValue
        if let existing = try fetchSubscriptionRecord(feedKey: key) {
            guard existing.statusRaw != SubscriptionStatus.active.rawValue else { return }
            existing.statusRaw = SubscriptionStatus.active.rawValue
        } else {
            guard let feed = try fetchFeed(feedKey: key) else { return }
            let subscription = SubscriptionRecord(
                feedKey: key, statusRaw: SubscriptionStatus.active.rawValue,
                subscribedAt: subscribedAt, autoDownloadEnabled: false
            )
            modelContext.insert(subscription)
            subscription.feed = feed
        }
        try saveOrRollback()
    }

    public func deletePodcast(feedKey: FeedKey) async throws -> DeletePodcastResult {
        deletePodcast(feedKey: feedKey, syncUserID: nil).result
    }

    func deletePodcast(feedKey: FeedKey, syncUserID: String?) -> (result: DeletePodcastResult, files: Set<String>) {
        let key = feedKey.rawValue
        do {
            let episodes = try modelContext.fetch(
                FetchDescriptor<EpisodeRecord>(predicate: #Predicate { $0.feedKey == key })
            )
            let states = try modelContext.fetch(
                FetchDescriptor<EpisodeStateRecord>(predicate: #Predicate { $0.feedKey == key })
            )
            let aliases = try modelContext.fetch(
                FetchDescriptor<FeedAliasRecord>(predicate: #Predicate { $0.feedKey == key })
            )
            let queue = try modelContext.fetch(
                FetchDescriptor<QueueEntryRecord>(predicate: #Predicate { $0.feedKey == key })
            )
            let favorites = try modelContext.fetch(
                FetchDescriptor<FavoriteRecord>(predicate: #Predicate { $0.feedKey == key })
            )
            let history = try modelContext.fetch(
                FetchDescriptor<ListeningHistoryRecord>(predicate: #Predicate { $0.feedKey == key })
            )
            let jobs = try modelContext.fetch(
                FetchDescriptor<DownloadJobRecord>(predicate: #Predicate { $0.feedKey == key })
            )
            let assets = try modelContext.fetch(
                FetchDescriptor<DownloadAssetRecord>(predicate: #Predicate { $0.feedKey == key })
            )
            var files = Set(assets.compactMap(\.relativePath))
            for job in jobs {
                files.insert(DownloadFileNaming.temporaryRelativePath(
                    feedKey: feedKey, episodeKey: EpisodeKey(rawValue: job.episodeKey, source: .guid)
                ))
            }
            if let syncUserID {
                try recordPodcastDeletionTombstones(
                    key: key, userID: syncUserID, queue: queue, favorites: favorites
                )
            }

            for row in episodes { modelContext.delete(row) }
            for row in states { modelContext.delete(row) }
            for row in aliases { modelContext.delete(row) }
            for row in queue { modelContext.delete(row) }
            for row in favorites { modelContext.delete(row) }
            for row in history { modelContext.delete(row) }
            for row in jobs { modelContext.delete(row) }
            for row in assets { modelContext.delete(row) }
            if !queue.isEmpty {
                let remaining = try modelContext.fetch(FetchDescriptor<QueueEntryRecord>(
                    predicate: #Predicate { $0.feedKey != key },
                    sortBy: [SortDescriptor(\.sortIndex), SortDescriptor(\.compositeKey)]
                ))
                for (index, row) in remaining.enumerated() { row.sortIndex = index }
            }
            if let subscription = try fetchSubscriptionRecord(feedKey: key) { modelContext.delete(subscription) }
            if let feed = try fetchFeed(feedKey: key) { modelContext.delete(feed) }

            try Task.checkCancellation()
            try modelContext.save()
            return (DeletePodcastResult(
                feedKey: feedKey, removedEpisodes: episodes.count, removedStates: states.count,
                removedAliases: aliases.count
            ), files)
        } catch {
            modelContext.rollback()
            return (DeletePodcastResult(
                feedKey: feedKey, removedEpisodes: 0, removedStates: 0, removedAliases: 0,
                incompleteMessage: String(describing: error)
            ), [])
        }
    }

    private func recordPodcastDeletionTombstones(
        key: String, userID: String, queue: [QueueEntryRecord], favorites: [FavoriteRecord]
    ) throws {
        let podcast = try modelContext.fetch(FetchDescriptor<CloudPodcastMapRecord>(
            predicate: #Predicate { $0.feedKey == key }
        )).first
        if let cloudID = podcast?.cloudPodcastID {
            try insertTombstoneIfNeeded(kind: .subscription, cloudID: cloudID, userID: userID)
        }
        for row in queue {
            if let cloudID = try fetchCloudEpisodeMap(compositeKey: row.compositeKey)?.cloudEpisodeID {
                try insertTombstoneIfNeeded(kind: .queue, cloudID: cloudID, userID: userID)
            }
        }
        for row in favorites {
            if let cloudID = try fetchCloudEpisodeMap(compositeKey: row.compositeKey)?.cloudEpisodeID {
                try insertTombstoneIfNeeded(kind: .favorite, cloudID: cloudID, userID: userID)
            }
        }
    }

    public func fetchSubscription(feedKey: FeedKey) async throws -> SubscriptionSnapshot? {
        try makeSubscriptionSnapshot(feedKey: feedKey)
    }

    public func listSubscriptions(includingCancelled: Bool) async throws -> [SubscriptionSnapshot] {
        let descriptor = FetchDescriptor<SubscriptionRecord>(
            sortBy: [SortDescriptor(\.subscribedAt, order: .forward)]
        )
        let records = try modelContext.fetch(descriptor)
        let snapshots = records.map(makeSnapshot(from:))
        if includingCancelled {
            return snapshots
        }
        return snapshots.filter { $0.status == .active }
    }

    public func listEpisodes(feedKey: FeedKey, limit: Int, offset: Int) async throws -> [EpisodeSnapshot] {
        var descriptor = FetchDescriptor<EpisodeRecord>(
            predicate: #Predicate { $0.feedKey == feedKey.rawValue },
            sortBy: [SortDescriptor(\.pubDate, order: .reverse), SortDescriptor(\.compositeKey)]
        )
        descriptor.fetchLimit = limit
        descriptor.fetchOffset = offset
        let records = try modelContext.fetch(descriptor)
        return records.map(makeEpisodeSnapshot(from:))
    }

    public func recentEpisodes(for feedKeys: [FeedKey], limitPerFeed: Int) async throws -> [FeedKey: [EpisodeSnapshot]] {
        guard !feedKeys.isEmpty, limitPerFeed > 0 else { return [:] }
        let ids = feedKeys.map(\.rawValue)
        var descriptor = FetchDescriptor<EpisodeRecord>(
            predicate: #Predicate { ids.contains($0.feedKey) },
            sortBy: [SortDescriptor(\.pubDate, order: .reverse), SortDescriptor(\.compositeKey)]
        )
        descriptor.includePendingChanges = false
        var results: [FeedKey: [EpisodeSnapshot]] = [:]
        var remaining = Set(feedKeys)
        for record in try modelContext.fetch(descriptor, batchSize: 128) {
            try Task.checkCancellation()
            let feedKey = FeedKey(rawValue: record.feedKey)
            guard remaining.contains(feedKey) else { continue }
            results[feedKey, default: []].append(makeEpisodeSnapshot(from: record))
            if results[feedKey]?.count == limitPerFeed {
                remaining.remove(feedKey)
                if remaining.isEmpty { break }
            }
        }
        return results
    }

    public func updateAutoDownload(
        feedKey: FeedKey,
        enabled: Bool,
        limit: AutoDownloadLimit
    ) async throws -> SubscriptionSnapshot {
        guard let subscription = try fetchSubscriptionRecord(feedKey: feedKey.rawValue) else {
            throw PersistenceError.notFound
        }
        subscription.autoDownloadEnabled = enabled
        subscription.autoDownloadLimit = limit.rawValue
        try saveOrRollback()
        guard let snapshot = try makeSubscriptionSnapshot(feedKey: feedKey) else {
            throw PersistenceError.notFound
        }
        return snapshot
    }

    public func episode(feedKey: FeedKey, episodeKey: EpisodeKey) async throws -> EpisodeSnapshot? {
        try fetchEpisode(compositeKey: "\(feedKey.rawValue)|\(episodeKey.rawValue)")
            .map(makeEpisodeSnapshot(from:))
    }

    public func episodes(withIDs ids: Set<String>) throws -> [EpisodeSnapshot] {
        var snapshots: [EpisodeSnapshot] = []
        var remaining = Array(ids)[...]
        while !remaining.isEmpty {
            let batch = Array(remaining.prefix(128))
            remaining = remaining.dropFirst(batch.count)
            let descriptor = FetchDescriptor<EpisodeRecord>(
                predicate: #Predicate { batch.contains($0.compositeKey) }
            )
            snapshots.append(contentsOf: try modelContext.fetch(descriptor).map(makeEpisodeSnapshot(from:)))
        }
        return snapshots
    }

    public func completedEpisodeIDs(in ids: [String]) throws -> Set<String> {
        guard !ids.isEmpty else { return [] }
        let descriptor = FetchDescriptor<EpisodeStateRecord>(
            predicate: #Predicate { $0.isCompleted && ids.contains($0.compositeKey) }
        )
        return Set(try modelContext.fetch(descriptor).map(\.compositeKey))
    }

    public func latestEpisodes(limit: Int, offset: Int) throws -> [EpisodeSnapshot] {
        guard limit > 0 else { return [] }
        var descriptor = try activeEpisodeDescriptor()
        descriptor.fetchLimit = limit
        descriptor.fetchOffset = offset
        return try modelContext.fetch(descriptor).map(makeEpisodeSnapshot(from:))
    }

    public func unplayedEpisodes(excluding excluded: Set<String>, limit: Int, offset: Int = 0) throws -> [EpisodeSnapshot] {
        guard limit > 0 else { return [] }
        var descriptor = try activeEpisodeDescriptor()
        let pageSize = 128
        descriptor.fetchLimit = pageSize
        var skipped = 0
        var result: [EpisodeSnapshot] = []
        while result.count < limit {
            let page = try modelContext.fetch(descriptor)
            let completed = try completedEpisodeIDs(in: page.map(\.compositeKey))
            for record in page where !excluded.contains(record.compositeKey) && !completed.contains(record.compositeKey) {
                if skipped < offset {
                    skipped += 1
                } else {
                    result.append(makeEpisodeSnapshot(from: record))
                    if result.count == limit { return result }
                }
            }
            if page.count < pageSize { break }
            descriptor.fetchOffset = (descriptor.fetchOffset ?? 0) + page.count
        }
        return result
    }

    private func activeEpisodeDescriptor() throws -> FetchDescriptor<EpisodeRecord> {
        let activeStatus = SubscriptionStatus.active.rawValue
        let activeKeys = try modelContext.fetch(FetchDescriptor<SubscriptionRecord>(
            predicate: #Predicate { $0.statusRaw == activeStatus }
        )).map(\.feedKey)
        return FetchDescriptor<EpisodeRecord>(
            predicate: #Predicate { activeKeys.contains($0.feedKey) },
            sortBy: [SortDescriptor(\.pubDate, order: .reverse), SortDescriptor(\.compositeKey)]
        )
    }

    public func searchTitles(query: String, limit: Int) async throws -> [SearchHit] {
        let podcasts = try await searchPage(query: query, kind: .podcast, limit: limit, offset: 0).hits
        let episodes = try await searchPage(query: query, kind: .episode, limit: limit - podcasts.count, offset: 0).hits
        return podcasts + episodes
    }

    public func searchPage(query: String, kind: SearchHit.Kind, limit: Int, offset: Int) async throws -> SearchPage {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, limit > 0, offset >= 0 else { return SearchPage() }
        let needed = offset + limit + 1
        var titleHits: [SearchHit] = []
        var summaryHits: [SearchHit] = []

        func add(title: String, summary: String?, makeHit: () -> SearchHit) {
            if SearchMatching.matches(title: title, query: trimmed) {
                titleHits.append(makeHit())
            } else if summaryHits.count < needed, let summary, !summary.isEmpty,
                      SearchMatching.matches(title: PlainTextHTML.strip(summary), query: trimmed) {
                summaryHits.append(makeHit())
            }
        }

        let batchSize = 128
        switch kind {
        case .podcast:
            let activeStatus = SubscriptionStatus.active.rawValue
            var descriptor = FetchDescriptor<SubscriptionRecord>(
                predicate: #Predicate { $0.statusRaw == activeStatus },
                sortBy: [SortDescriptor(\.feedKey)]
            )
            descriptor.fetchLimit = batchSize
            while titleHits.count < needed {
                try Task.checkCancellation()
                let page = try modelContext.fetch(descriptor)
                for subscription in page {
                    guard let feed = subscription.feed else { continue }
                    add(title: feed.title, summary: feed.summary) {
                        SearchHit(kind: .podcast, feedKey: FeedKey(rawValue: feed.feedKey),
                                  title: feed.title, subtitle: feed.author)
                    }
                    if titleHits.count == needed { break }
                }
                if page.count < batchSize { break }
                descriptor.fetchOffset = (descriptor.fetchOffset ?? 0) + page.count
            }
        case .episode:
            var descriptor = FetchDescriptor<EpisodeRecord>(
                sortBy: [SortDescriptor(\.pubDate, order: .reverse), SortDescriptor(\.compositeKey)]
            )
            descriptor.fetchLimit = batchSize
            while titleHits.count < needed {
                try Task.checkCancellation()
                let page = try modelContext.fetch(descriptor)
                for episode in page {
                    add(title: episode.title, summary: episode.summary) {
                        let snapshot = makeEpisodeSnapshot(from: episode)
                        return SearchHit(
                            kind: .episode, feedKey: snapshot.feedKey, episodeKey: snapshot.episodeKey,
                            title: snapshot.title, enclosureURL: snapshot.enclosureURL,
                            durationMs: snapshot.durationMs, episodeLink: snapshot.link
                        )
                    }
                    if titleHits.count == needed { break }
                }
                if page.count < batchSize { break }
                descriptor.fetchOffset = (descriptor.fetchOffset ?? 0) + page.count
            }
        }
        let matches = titleHits + summaryHits
        return SearchPage(
            hits: Array(matches.dropFirst(offset).prefix(limit)),
            nextOffset: matches.count >= needed ? offset + limit : nil
        )
    }

    // MARK: - Episode upsert + identity upgrade

    @discardableResult
    private func upsertEpisodes(
        feedKey: String, episodes: [ParsedEpisode]
    ) throws -> (inserted: [EpisodeSnapshot], hasDeferredIdentityUpgrades: Bool) {
        let existingDescriptor = FetchDescriptor<EpisodeRecord>(
            predicate: #Predicate { $0.feedKey == feedKey }
        )
        let existingRecords = try modelContext.fetch(existingDescriptor)
        let existingViews = existingRecords.map { record in
            let source = EpisodeIdentitySource(rawValue: record.identitySourceRaw) ?? .guid
            return (
                record,
                EpisodeIdentityUpgrade.ExistingEpisode(
                    episodeKey: EpisodeKey(rawValue: record.episodeKey, source: source),
                    guid: record.guid,
                    link: record.link,
                    enclosureURL: record.enclosureURL,
                    title: record.title,
                    pubDate: record.pubDate
                )
            )
        }

        // Preserve already-persisted link keys when only URL spelling differs.
        let linkRecords = Dictionary(grouping: existingViews.compactMap { pair -> (String, EpisodeRecord)? in
            guard pair.1.episodeKey.source == .link,
                  let key = EpisodeKey.resolve(guid: nil, link: pair.1.link, enclosureURL: nil, title: nil, pubDate: nil)
            else { return nil }
            return (key.rawValue, pair.0)
        }, by: { $0.0 })
        let existingIdentities = existingViews.map(\.1)

        var inserted: [EpisodeSnapshot] = []
        var hasDeferredIdentityUpgrades = false
        for episode in episodes {
            if let upgrade = EpisodeIdentityUpgrade.uniqueUpgradeCandidate(
                incoming: episode,
                existing: existingIdentities
            ),
               let pair = existingViews.first(where: { $0.1.episodeKey == upgrade.episodeKey }) {
                let record = pair.0
                let newComposite = "\(feedKey)|\(episode.episodeKey.rawValue)"
                if let existing = try fetchEpisode(compositeKey: newComposite) {
                    applyEpisodeFields(existing, from: episode)
                } else if try fetchDownloadJob(compositeKey: record.compositeKey) != nil {
                    // A download job may still own a transfer or resume data under the old key.
                    applyEpisodeFields(record, from: episode)
                    hasDeferredIdentityUpgrades = true
                } else {
                    try migrateEpisodeIdentity(record: record, feedKey: feedKey, to: episode)
                }
                continue
            }

            let composite = "\(feedKey)|\(episode.episodeKey.rawValue)"
            if let existing = try fetchEpisode(compositeKey: composite) {
                applyEpisodeFields(existing, from: episode)
            } else if episode.episodeKey.source == .link,
                      let equivalent = linkRecords[episode.episodeKey.rawValue], equivalent.count == 1,
                      let record = equivalent.first?.1 {
                applyEpisodeFields(record, from: episode)
            } else {
                let record = EpisodeRecord(
                    feedKey: feedKey,
                    episodeKey: episode.episodeKey.rawValue,
                    identitySourceRaw: episode.episodeKey.source.rawValue,
                    title: episode.title,
                    guid: episode.guid,
                    link: episode.link,
                    enclosureURL: episode.enclosureURL,
                    pubDate: episode.pubDate,
                    durationMs: episode.durationMs,
                    summary: episode.summary,
                    author: episode.author,
                    artworkURL: episode.artworkURL
                )
                modelContext.insert(record)
                inserted.append(makeEpisodeSnapshot(from: record))
            }
        }
        return (inserted, hasDeferredIdentityUpgrades)
    }

    private func migrateEpisodeIdentity(
        record: EpisodeRecord,
        feedKey: String,
        to episode: ParsedEpisode
    ) throws {
        let oldComposite = record.compositeKey
        let newComposite = "\(feedKey)|\(episode.episodeKey.rawValue)"
        record.compositeKey = newComposite
        record.episodeKey = episode.episodeKey.rawValue
        record.identitySourceRaw = episode.episodeKey.source.rawValue
        applyEpisodeFields(record, from: episode)
        record.contentUpdatedAt = Date()
        try retargetEpisodeReferences(from: oldComposite, feedKey: feedKey, to: episode)

        var stateDescriptor = FetchDescriptor<EpisodeStateRecord>(
            predicate: #Predicate { $0.compositeKey == oldComposite }
        )
        stateDescriptor.fetchLimit = 1
        if let state = try modelContext.fetch(stateDescriptor).first {
            state.compositeKey = newComposite
            state.episodeKey = episode.episodeKey.rawValue
            state.identitySourceRaw = episode.episodeKey.source.rawValue
            if !episode.title.isEmpty {
                state.title = episode.title
            }
            state.enclosureURL = episode.enclosureURL ?? state.enclosureURL
        }
    }

    /// Queue, favorites, downloads, history, and cloud maps key off the same composite id.
    /// The stored download path stays put: it already names the file on disk.
    private func retargetEpisodeReferences(
        from oldComposite: String,
        feedKey: String,
        to episode: ParsedEpisode
    ) throws {
        let newEpisodeKey = episode.episodeKey.rawValue
        let newComposite = "\(feedKey)|\(newEpisodeKey)"
        let source = episode.episodeKey.source.rawValue
        if oldComposite == newComposite { return }

        if let row = try fetchQueue(compositeKey: oldComposite) {
            if try fetchQueue(compositeKey: newComposite) != nil {
                modelContext.delete(row)
            } else {
                row.compositeKey = newComposite
                row.episodeKey = newEpisodeKey
                row.identitySourceRaw = source
                if !episode.title.isEmpty { row.title = episode.title }
                if let enclosure = episode.enclosureURL { row.enclosureURL = enclosure }
            }
        }
        if let row = try fetchFavorite(compositeKey: oldComposite) {
            if try fetchFavorite(compositeKey: newComposite) != nil {
                modelContext.delete(row)
            } else {
                row.compositeKey = newComposite
                row.episodeKey = newEpisodeKey
                row.identitySourceRaw = source
                if !episode.title.isEmpty { row.title = episode.title }
                if let enclosure = episode.enclosureURL { row.enclosureURL = enclosure }
            }
        }
        if let row = try fetchHistory(compositeKey: oldComposite) {
            if try fetchHistory(compositeKey: newComposite) != nil {
                modelContext.delete(row)
            } else {
                row.compositeKey = newComposite
                row.episodeKey = newEpisodeKey
                row.identitySourceRaw = source
                if !episode.title.isEmpty { row.title = episode.title }
                if let enclosure = episode.enclosureURL { row.enclosureURL = enclosure }
            }
        }
        if let row = try fetchDownloadAsset(compositeKey: oldComposite) {
            if try fetchDownloadAsset(compositeKey: newComposite) != nil {
                modelContext.delete(row)
            } else {
                row.compositeKey = newComposite
                row.episodeKey = newEpisodeKey
                if !episode.title.isEmpty { row.title = episode.title }
                if let enclosure = episode.enclosureURL { row.enclosureURL = enclosure }
            }
        }
        if let row = try fetchCloudEpisodeMap(compositeKey: oldComposite) {
            if try fetchCloudEpisodeMap(compositeKey: newComposite) != nil {
                modelContext.delete(row)
            } else {
                row.compositeKey = newComposite
                row.episodeKey = newEpisodeKey
            }
        }
    }

    private func fetchQueue(compositeKey: String) throws -> QueueEntryRecord? {
        var descriptor = FetchDescriptor<QueueEntryRecord>(
            predicate: #Predicate { $0.compositeKey == compositeKey }
        )
        descriptor.fetchLimit = 1
        return try modelContext.fetch(descriptor).first
    }

    private func fetchFavorite(compositeKey: String) throws -> FavoriteRecord? {
        var descriptor = FetchDescriptor<FavoriteRecord>(
            predicate: #Predicate { $0.compositeKey == compositeKey }
        )
        descriptor.fetchLimit = 1
        return try modelContext.fetch(descriptor).first
    }

    private func fetchHistory(compositeKey: String) throws -> ListeningHistoryRecord? {
        var descriptor = FetchDescriptor<ListeningHistoryRecord>(
            predicate: #Predicate { $0.compositeKey == compositeKey }
        )
        descriptor.fetchLimit = 1
        return try modelContext.fetch(descriptor).first
    }

    private func fetchDownloadAsset(compositeKey: String) throws -> DownloadAssetRecord? {
        var descriptor = FetchDescriptor<DownloadAssetRecord>(
            predicate: #Predicate { $0.compositeKey == compositeKey }
        )
        descriptor.fetchLimit = 1
        return try modelContext.fetch(descriptor).first
    }

    private func fetchDownloadJob(compositeKey: String) throws -> DownloadJobRecord? {
        var descriptor = FetchDescriptor<DownloadJobRecord>(
            predicate: #Predicate { $0.compositeKey == compositeKey }
        )
        descriptor.fetchLimit = 1
        return try modelContext.fetch(descriptor).first
    }

    private func fetchCloudEpisodeMap(compositeKey: String) throws -> CloudEpisodeMapRecord? {
        var descriptor = FetchDescriptor<CloudEpisodeMapRecord>(
            predicate: #Predicate { $0.compositeKey == compositeKey }
        )
        descriptor.fetchLimit = 1
        return try modelContext.fetch(descriptor).first
    }

    private func applyEpisodeFields(_ record: EpisodeRecord, from episode: ParsedEpisode) {
        let changed = record.title != episode.title
            || record.guid != episode.guid
            || record.link != episode.link
            || record.enclosureURL != episode.enclosureURL
            || record.pubDate != episode.pubDate
            || record.durationMs != episode.durationMs
            || record.summary != episode.summary
            || record.author != episode.author
        record.title = episode.title
        record.guid = episode.guid
        record.link = episode.link
        record.enclosureURL = episode.enclosureURL
        record.pubDate = episode.pubDate
        record.durationMs = episode.durationMs
        record.summary = episode.summary
        record.author = episode.author
        record.artworkURL = episode.artworkURL
        if changed {
            record.contentUpdatedAt = Date()
        }
    }

    // MARK: - Helpers

    private func ensureAlias(aliasURL: String, feedKey: String) throws {
        if let existing = try fetchAlias(aliasURL: aliasURL) {
            existing.feedKey = feedKey
            return
        }
        modelContext.insert(FeedAliasRecord(aliasURL: aliasURL, feedKey: feedKey))
    }

    private func saveOrRollback() throws {
        do {
            try modelContext.save()
        } catch {
            modelContext.rollback()
            throw PersistenceError.saveFailed(String(describing: error))
        }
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

    private func fetchEpisode(compositeKey: String) throws -> EpisodeRecord? {
        var descriptor = FetchDescriptor<EpisodeRecord>(
            predicate: #Predicate { $0.compositeKey == compositeKey }
        )
        descriptor.fetchLimit = 1
        return try modelContext.fetch(descriptor).first
    }

    private func fetchAlias(aliasURL: String) throws -> FeedAliasRecord? {
        var descriptor = FetchDescriptor<FeedAliasRecord>(
            predicate: #Predicate { $0.aliasURL == aliasURL }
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
                summary: feed.summary,
                artworkURL: feed.artworkURL,
                updatedAt: feed.updatedAt
            )
        } else {
            feedSnapshot = nil
        }
        return SubscriptionSnapshot(
            feedKey: FeedKey(rawValue: record.feedKey),
            status: status,
            subscribedAt: record.subscribedAt,
            lastRefreshedAt: record.lastRefreshedAt,
            lastRefreshError: record.lastRefreshError,
            autoDownloadEnabled: record.autoDownloadEnabled,
            autoDownloadLimit: AutoDownloadLimit(rawValue: record.autoDownloadLimit) ?? .one,
            feed: feedSnapshot
        )
    }

    private func makeEpisodeSnapshot(from record: EpisodeRecord) -> EpisodeSnapshot {
        let source = EpisodeIdentitySource(rawValue: record.identitySourceRaw) ?? .guid
        return EpisodeSnapshot(
            feedKey: FeedKey(rawValue: record.feedKey),
            episodeKey: EpisodeKey(rawValue: record.episodeKey, source: source),
            title: record.title,
            pubDate: record.pubDate,
            durationMs: record.durationMs,
            enclosureURL: record.enclosureURL,
            summary: record.summary,
            guid: record.guid,
            link: record.link,
            contentUpdatedAt: record.contentUpdatedAt,
            artworkURL: record.artworkURL
        )
    }
}
