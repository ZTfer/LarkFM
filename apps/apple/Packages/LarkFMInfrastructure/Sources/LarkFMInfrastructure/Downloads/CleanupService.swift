import Foundation
import LarkFMCore

public enum CleanupScope: Hashable, Sendable {
    case episode(feedKey: FeedKey, episodeKey: EpisodeKey)
    case selection(Set<String>)
    case podcast(FeedKey)
    case keepNewest(feedKey: FeedKey, count: Int)
    case globalPlayedDownloads
    case artwork
    case allCaches
    case globalKeepNewest(Int)

    var includesArtwork: Bool { self == .allCaches || self == .artwork }
}

public struct CleanupEstimate: Hashable, Sendable {
    public let candidateCount: Int
    public let estimatedBytes: Int64
    public let protectedCount: Int

    public init(candidateCount: Int, estimatedBytes: Int64, protectedCount: Int) {
        self.candidateCount = candidateCount
        self.estimatedBytes = estimatedBytes
        self.protectedCount = protectedCount
    }
}

public struct CleanupPlan: Sendable {
    public let scope: CleanupScope
    public let estimate: CleanupEstimate
    fileprivate let audio: [DownloadAssetSnapshot: StorageFile]
    fileprivate let artwork: Set<StorageFile>
}

@MainActor
public final class CleanupService {
    private let downloads: DownloadCoordinator
    private let store: DownloadStore
    private let files: DownloadFileStore
    private let episodeState: () -> (any EpisodeStateRepository)?
    private let currentPlayback: () -> EpisodePlaybackIdentity?
    private let artwork: ArtworkImageLoader
    private let storeURL: URL?
    private let episodeDate: (FeedKey, EpisodeKey) async -> Date?
    private let subscriptionEpisodes: (FeedKey) async throws -> [EpisodeSnapshot]

    public init(
        downloads: DownloadCoordinator,
        store: DownloadStore,
        files: DownloadFileStore,
        episodeState: @escaping () -> (any EpisodeStateRepository)?,
        currentPlayback: @escaping () -> EpisodePlaybackIdentity?,
        subscriptionEpisodes: @escaping (FeedKey) async throws -> [EpisodeSnapshot],
        episodeDate: @escaping (FeedKey, EpisodeKey) async -> Date? = { _, _ in nil },
        storeURL: URL? = nil,
        artwork: ArtworkImageLoader = .shared
    ) {
        self.downloads = downloads
        self.store = store
        self.files = files
        self.episodeState = episodeState
        self.currentPlayback = currentPlayback
        self.subscriptionEpisodes = subscriptionEpisodes
        self.episodeDate = episodeDate
        self.artwork = artwork
        self.storeURL = storeURL
    }

    public func usage() async -> (audio: Int64, artwork: Int64) {
        let snapshot = await storageSnapshot()
        return (snapshot.audio, snapshot.artwork)
    }

    public func artworkBytes() async -> Int64 {
        await artwork.diskUsage().bytes
    }

    public func storageSnapshot() async -> StorageSnapshot {
        let assets = downloads.assets
        let imageBytes = await artworkBytes()
        let snapshot = await Task.detached(priority: .utility) { [files, storeURL] in
            StorageSnapshot(assets: assets, files: files, artworkBytes: imageBytes, storeURL: storeURL)
        }.value
        let visible = Set(snapshot.episodes.map(\.id))
        let missing = assets.filter { $0.isValid && !visible.contains($0.id) }
        if !missing.isEmpty, (try? await store.invalidateMissing(missing, files: files)) == true {
            await downloads.reloadSnapshots()
        }
        return snapshot
    }

    public func prepare(_ scope: CleanupScope) async throws -> CleanupPlan {
        let targets = try await candidates(for: scope)
        let removable = targets.filter { !isProtected($0) }
        let audio = try await Task.detached(priority: .utility) { [files] in
            var versions: [DownloadAssetSnapshot: StorageFile] = [:]
            for asset in removable {
                guard let path = asset.relativePath else { continue }
                versions[asset] = try StorageFile.read(files.absoluteURL(relativePath: path))
            }
            return versions
        }.value
        let images = scope.includesArtwork ? Set(await artwork.artworkFiles()) : []
        let estimate = CleanupEstimate(
            candidateCount: audio.count + images.count,
            estimatedBytes: audio.values.reduce(0) { $0 + $1.bytes } + images.reduce(0) { $0 + $1.bytes },
            protectedCount: targets.count - removable.count
        )
        return CleanupPlan(scope: scope, estimate: estimate, audio: audio, artwork: images)
    }

    public func estimate(_ scope: CleanupScope) async -> CleanupEstimate {
        (try? await prepare(scope).estimate) ?? CleanupEstimate(candidateCount: 0, estimatedBytes: 0, protectedCount: 0)
    }

    public func perform(_ scope: CleanupScope, confirmed plan: CleanupPlan? = nil) async -> CleanupReport {
        let targets: [DownloadAssetSnapshot]
        do {
            if let plan, plan.scope != scope { throw CocoaError(.userCancelled) }
            // Re-evaluate retention rules, but never expand the confirmed set.
            targets = try await candidates(for: scope).filter { asset in
                guard let plan else { return true }
                return plan.audio[asset] != nil
            }
        } catch {
            return CleanupReport(removedFiles: 0, skippedProtected: 0, freedBytes: 0, failures: [error.localizedDescription])
        }
        var removed = 0
        var skipped = plan?.estimate.protectedCount ?? 0
        var freed: Int64 = 0
        var failures: [String] = []

        for asset in targets {
            if isProtected(asset) {
                skipped += 1
                continue
            }
            do {
                if let relative = asset.relativePath,
                   let file = try StorageFile.read(files.absoluteURL(relativePath: relative)) {
                    if let plan, plan.audio[asset] != file { continue }
                    try FileManager.default.removeItem(at: file.url)
                    freed += file.bytes
                    removed += 1
                }
                try await store.deleteCleanedAsset(asset)
            } catch {
                failures.append(String(describing: error))
            }
        }
        if scope.includesArtwork {
            let images = await artwork.clearDisk(confirmed: plan?.artwork)
            removed += images.files
            freed += images.bytes
            failures += images.failures
        }
        await downloads.reloadSnapshots()
        return CleanupReport(
            removedFiles: removed,
            skippedProtected: skipped,
            freedBytes: freed,
            failures: failures
        )
    }

    private func isProtected(_ asset: DownloadAssetSnapshot) -> Bool {
        if let current = currentPlayback(),
           current.feedKey == asset.feedKey,
           current.episodeKey.rawValue == asset.episodeKey.rawValue {
            return true
        }
        let active = downloads.jobs.contains {
            $0.feedKey == asset.feedKey
                && $0.episodeKey.rawValue == asset.episodeKey.rawValue
                && ($0.status == .downloading || $0.status == .pending || $0.status == .paused)
        }
        return active
    }

    // List actions must not silently delete hidden records. Clear All Caches
    // remains available for invalid assets.
    private func visibleDownloads(_ assets: [DownloadAssetSnapshot]) async -> [DownloadAssetSnapshot] {
        await Task.detached(priority: .utility) { [files] in
            assets.filter { asset in
                guard asset.isValid, let path = asset.relativePath else { return false }
                return files.fileExists(relativePath: path)
            }
        }.value
    }

    private func candidates(for scope: CleanupScope) async throws -> [DownloadAssetSnapshot] {
        let assets = scope == .artwork ? [] : try await store.listAssets()
        switch scope {
        case .artwork:
            return []
        case .episode(let feedKey, let episodeKey):
            return assets.filter {
                $0.feedKey == feedKey && $0.episodeKey.rawValue == episodeKey.rawValue
            }
        case .selection(let ids):
            return await visibleDownloads(assets.filter { ids.contains($0.id) })
        case .podcast(let key):
            return await visibleDownloads(assets.filter { $0.feedKey == key })
        case .keepNewest(let feedKey, let count):
            let podcastAssets = assets.filter { $0.feedKey == feedKey }
            let episodes = (try? await subscriptionEpisodes(feedKey)) ?? []
            let newestKeys = Set(
                episodes
                    .sorted { ($0.pubDate ?? .distantPast) > ($1.pubDate ?? .distantPast) }
                    .prefix(max(0, count))
                    .map(\.episodeKey.rawValue)
            )
            return podcastAssets.filter { !newestKeys.contains($0.episodeKey.rawValue) }
        case .allCaches:
            return assets
        case .globalKeepNewest(let count):
            var dated: [(asset: DownloadAssetSnapshot, date: Date)] = []
            for asset in assets {
                let publication = await episodeDate(asset.feedKey, asset.episodeKey)
                dated.append((asset, publication ?? .distantPast))
            }
            let sorted = dated.sorted {
                $0.date == $1.date ? $0.asset.id < $1.asset.id : $0.date > $1.date
            }
            let valid = sorted.filter {
                guard $0.asset.isValid, let path = $0.asset.relativePath else { return false }
                return files.fileExists(relativePath: path)
            }
            let keep = Set(valid.prefix(max(0, count)).map { $0.asset.id })
            return assets.filter { !keep.contains($0.id) }
        case .globalPlayedDownloads:
            guard let stateRepo = episodeState() else { return [] }
            var played: [DownloadAssetSnapshot] = []
            for asset in assets {
                if let state = try? await stateRepo.fetchState(
                    feedKey: asset.feedKey,
                    episodeKey: asset.episodeKey
                ), state.isCompleted {
                    played.append(asset)
                }
            }
            return played
        }
    }
}
