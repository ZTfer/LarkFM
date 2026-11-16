import Foundation
import LarkFMCore

public enum CleanupScope: Hashable, Sendable {
    case episode(feedKey: FeedKey, episodeKey: EpisodeKey)
    case podcast(FeedKey)
    case keepNewest(feedKey: FeedKey, count: Int)
    case globalPlayedDownloads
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

@MainActor
public final class CleanupService {
    private let downloads: DownloadCoordinator
    private let store: DownloadStore
    private let files: DownloadFileStore
    private let episodeState: () -> (any EpisodeStateRepository)?
    private let currentPlayback: () -> EpisodePlaybackIdentity?
    private let subscriptionEpisodes: (FeedKey) async throws -> [EpisodeSnapshot]

    public init(
        downloads: DownloadCoordinator,
        store: DownloadStore,
        files: DownloadFileStore,
        episodeState: @escaping () -> (any EpisodeStateRepository)?,
        currentPlayback: @escaping () -> EpisodePlaybackIdentity?,
        subscriptionEpisodes: @escaping (FeedKey) async throws -> [EpisodeSnapshot]
    ) {
        self.downloads = downloads
        self.store = store
        self.files = files
        self.episodeState = episodeState
        self.currentPlayback = currentPlayback
        self.subscriptionEpisodes = subscriptionEpisodes
    }

    public func estimate(_ scope: CleanupScope) async -> CleanupEstimate {
        let targets = await candidates(for: scope)
        let protected = targets.filter { isProtected($0) }.count
        let removable = targets.filter { !isProtected($0) }
        let bytes = removable.compactMap(\.byteSize).reduce(Int64(0), +)
        return CleanupEstimate(
            candidateCount: removable.count,
            estimatedBytes: bytes,
            protectedCount: protected
        )
    }

    public func perform(_ scope: CleanupScope) async -> CleanupReport {
        let targets = await candidates(for: scope)
        var removed = 0
        var skipped = 0
        var freed: Int64 = 0
        var failures: [String] = []

        for asset in targets {
            if isProtected(asset) {
                skipped += 1
                continue
            }
            do {
                if let relative = asset.relativePath {
                    let size = files.byteSize(relativePath: relative) ?? asset.byteSize ?? 0
                    try files.removeRelativePath(relative)
                    freed += size
                }
                try await store.deleteAsset(feedKey: asset.feedKey, episodeKey: asset.episodeKey)
                try await store.deleteJob(feedKey: asset.feedKey, episodeKey: asset.episodeKey)
                removed += 1
            } catch {
                failures.append(String(describing: error))
            }
        }
        await downloads.reconcileOnLaunch()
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

    private func candidates(for scope: CleanupScope) async -> [DownloadAssetSnapshot] {
        let assets = (try? await store.listAssets()) ?? []
        switch scope {
        case .episode(let feedKey, let episodeKey):
            return assets.filter {
                $0.feedKey == feedKey && $0.episodeKey.rawValue == episodeKey.rawValue
            }
        case .podcast(let feedKey):
            return assets.filter { $0.feedKey == feedKey }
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
