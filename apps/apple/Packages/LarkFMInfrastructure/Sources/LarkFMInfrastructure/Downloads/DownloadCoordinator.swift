import Foundation
import LarkFMCore
import Observation

@MainActor
@Observable
public final class DownloadCoordinator {
    public static let maxConcurrent = 2

    public private(set) var jobs: [DownloadJobSnapshot] = []
    public private(set) var assets: [DownloadAssetSnapshot] = []
    public private(set) var lastErrorMessage: String?
    public var revision: UInt64 = 0
    public private(set) var assetRevision: UInt64 = 0

    private let store: DownloadStore
    private let files: DownloadFileStore
    private let transport: any DownloadTransporting
    private var inFlight: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var liveProgress: [String: Double] = [:]
    @ObservationIgnored private var lastProgressUpdate: [String: TimeInterval] = [:]
    private var transferIDs: [String: UUID] = [:]
    private var pauseRequested: Set<String> = []
    private var cancelling: Set<String> = []
    private var stoppingFeeds: Set<FeedKey> = []
    private var isSuspended = false

    public init(
        store: DownloadStore,
        files: DownloadFileStore,
        transport: any DownloadTransporting = URLSessionDownloadTransport()
    ) {
        self.store = store
        self.files = files
        self.transport = transport
    }

    public func reconcileOnLaunch() async {
        await reloadSnapshots()
        // Mark incomplete jobs as paused so user can resume; drop orphan partials without jobs.
        // Update the in-memory snapshot before the partial sweep, or a job that was
        // `.downloading` still looks active and its `.partial` is deleted.
        for index in jobs.indices where jobs[index].status == .downloading || jobs[index].status == .pending {
            let job = jobs[index]
            let paused = DownloadJobSnapshot(
                feedKey: job.feedKey,
                episodeKey: job.episodeKey,
                title: job.title,
                enclosureURL: job.enclosureURL,
                status: .paused,
                progress: job.progress,
                errorMessage: job.errorMessage,
                updatedAt: Date()
            )
            jobs[index] = paused
            try? await store.upsertJob(paused)
        }

        for asset in assets {
            guard let relative = asset.relativePath else {
                if asset.isValid {
                    try? await store.upsertAsset(
                        DownloadAssetSnapshot(
                            feedKey: asset.feedKey,
                            episodeKey: asset.episodeKey,
                            title: asset.title,
                            enclosureURL: asset.enclosureURL,
                            relativePath: nil,
                            byteSize: nil,
                            isValid: false,
                            updatedAt: Date()
                        )
                    )
                }
                continue
            }
            if !files.fileExists(relativePath: relative) {
                try? await store.upsertAsset(
                    DownloadAssetSnapshot(
                        feedKey: asset.feedKey,
                        episodeKey: asset.episodeKey,
                        title: asset.title,
                        enclosureURL: asset.enclosureURL,
                        relativePath: relative,
                        byteSize: nil,
                        isValid: false,
                        updatedAt: Date()
                    )
                )
            }
        }

        let knownPaths = Set(assets.compactMap(\.relativePath))
        for name in files.listRelativeFiles() where name.hasSuffix(".audio") {
            if !knownPaths.contains(name) {
                try? files.removeRelativePath(name)
            }
        }
        for name in files.listRelativeFiles() where name.hasSuffix(".partial") {
            // Keep partials that still have a paused job; otherwise remove.
            let stem = String(name.dropLast(".partial".count))
            let hasJob = jobs.contains {
                DownloadFileNaming.relativePath(feedKey: $0.feedKey, episodeKey: $0.episodeKey) == stem
                    && ($0.status == .paused || $0.status == .pending)
            }
            if !hasJob {
                try? files.removeRelativePath(name)
            }
        }

        await reloadSnapshots()
        pumpQueue()
    }

    public func enqueue(
        feedKey: FeedKey,
        episodeKey: EpisodeKey,
        title: String,
        enclosureURL: String
    ) async -> Bool {
        await enqueueRequest(feedKey: feedKey, episodeKey: episodeKey, title: title, enclosureURL: enclosureURL) == .added
    }

    private enum EnqueueResult {
        case added, alreadyPresent, failed
    }

    private func enqueueRequest(
        feedKey: FeedKey,
        episodeKey: EpisodeKey,
        title: String,
        enclosureURL: String
    ) async -> EnqueueResult {
        guard !isSuspended, !stoppingFeeds.contains(feedKey),
              let url = URL(string: enclosureURL),
              url.host != nil, url.scheme == "http" || url.scheme == "https" else { return .failed }
        do {
            let job = DownloadJobSnapshot(
                feedKey: feedKey, episodeKey: episodeKey, title: title,
                enclosureURL: enclosureURL, status: .pending, progress: 0
            )
            guard try await store.enqueueIfNeeded(job, files: files) else { return .alreadyPresent }
        } catch {
            lastErrorMessage = error.localizedDescription
            return .failed
        }
        await reloadSnapshots()
        pumpQueue()
        return .added
    }

    public func enqueueBatch(_ episodes: [EpisodeSnapshot]) async -> BatchDownloadResult {
        var added = 0
        var already = 0
        var failed = 0
        for episode in episodes {
            let result = await enqueueRequest(
                feedKey: episode.feedKey,
                episodeKey: episode.episodeKey,
                title: episode.title,
                enclosureURL: episode.enclosureURL ?? ""
            )
            switch result {
            case .added: added += 1
            case .alreadyPresent: already += 1
            case .failed: failed += 1
            }
        }
        return BatchDownloadResult(added: added, alreadyPresent: already, failed: failed)
    }

    public func pause(feedKey: FeedKey, episodeKey: EpisodeKey) async {
        let key = "\(feedKey.rawValue)|\(episodeKey.rawValue)"
        guard pauseRequested.insert(key).inserted else { return }
        if let task = inFlight[key] {
            task.cancel()
            await task.value
        } else {
            do {
                try await store.pausePendingJob(feedKey: feedKey, episodeKey: episodeKey)
                await reloadSnapshots()
            } catch {
                lastErrorMessage = error.localizedDescription
                pauseRequested.remove(key)
            }
        }
    }

    public func resume(feedKey: FeedKey, episodeKey: EpisodeKey) async {
        guard !isSuspended, !stoppingFeeds.contains(feedKey) else { return }
        let key = "\(feedKey.rawValue)|\(episodeKey.rawValue)"
        if let task = inFlight[key], pauseRequested.contains(key) { await task.value }
        guard !isSuspended, !stoppingFeeds.contains(feedKey), !cancelling.contains(key) else { return }
        pauseRequested.remove(key)
        guard var job = try? await store.fetchJob(feedKey: feedKey, episodeKey: episodeKey),
              !isSuspended, !stoppingFeeds.contains(feedKey) else { return }
        if job.status == .paused || job.status == .failed {
            job = DownloadJobSnapshot(
                feedKey: job.feedKey,
                episodeKey: job.episodeKey,
                title: job.title,
                enclosureURL: job.enclosureURL,
                status: .pending,
                progress: job.progress,
                errorMessage: nil
            )
            try? await store.upsertJob(job)
            await reloadSnapshots()
            pumpQueue()
        }
    }

    public func cancel(feedKey: FeedKey, episodeKey: EpisodeKey) async {
        try? await cancelJob(feedKey: feedKey, episodeKey: episodeKey)
    }

    func pauseTransfersForRemoval(feedKey: FeedKey) async {
        stoppingFeeds.insert(feedKey)
        let prefix = "\(feedKey.rawValue)|"
        let active = inFlight.filter { $0.key.hasPrefix(prefix) }
        for (key, task) in active {
            pauseRequested.insert(key)
            task.cancel()
        }
        for task in active.values { await task.value }
    }

    func finishPodcastRemoval(feedKey: FeedKey) {
        stoppingFeeds.remove(feedKey)
        pumpQueue()
    }

    func suspend() async {
        isSuspended = true
        let active = inFlight
        for (key, task) in active {
            pauseRequested.insert(key)
            task.cancel()
        }
        for task in active.values { await task.value }
    }

    private func cancelJob(feedKey: FeedKey, episodeKey: EpisodeKey) async throws {
        let key = "\(feedKey.rawValue)|\(episodeKey.rawValue)"
        guard cancelling.insert(key).inserted else { return }
        defer {
            cancelling.remove(key)
            pumpQueue()
        }
        pauseRequested.remove(key)
        let task = inFlight[key]
        task?.cancel()
        await task?.value
        let partial = files.temporaryURL(feedKey: feedKey, episodeKey: episodeKey).lastPathComponent
        try files.removeRelativePath(partial)
        try await store.deleteJob(feedKey: feedKey, episodeKey: episodeKey)
        await reloadSnapshots()
        pumpQueue()
    }

    public func retry(feedKey: FeedKey, episodeKey: EpisodeKey) async {
        await resume(feedKey: feedKey, episodeKey: episodeKey)
    }

    public func localFileURL(feedKey: FeedKey, episodeKey: EpisodeKey) async -> URL? {
        guard let asset = try? await store.fetchAsset(feedKey: feedKey, episodeKey: episodeKey),
              asset.isValid,
              let relative = asset.relativePath,
              files.fileExists(relativePath: relative) else {
            if let asset = try? await store.fetchAsset(feedKey: feedKey, episodeKey: episodeKey),
               asset.isValid {
                try? await store.upsertAsset(
                    DownloadAssetSnapshot(
                        feedKey: asset.feedKey,
                        episodeKey: asset.episodeKey,
                        title: asset.title,
                        enclosureURL: asset.enclosureURL,
                        relativePath: asset.relativePath,
                        byteSize: asset.byteSize,
                        isValid: false,
                        updatedAt: Date()
                    )
                )
                await reloadSnapshots()
            }
            return nil
        }
        return files.absoluteURL(relativePath: relative)
    }

    public func applyAutoDownload(
        subscription: SubscriptionSnapshot,
        newlyInserted: [EpisodeSnapshot]
    ) async {
        guard subscription.autoDownloadEnabled else { return }
        _ = await enqueueBatch(subscription.autoDownloadLimit.eligibleEpisodes(newlyInserted))
    }

    // MARK: - Private

    private func pumpQueue() {
        guard !isSuspended else { return }
        let activeCount = inFlight.count
        let slots = Self.maxConcurrent - activeCount
        guard slots > 0 else { return }
        let pending = jobs.filter {
            $0.status == .pending && inFlight[$0.compositeKey] == nil &&
                !stoppingFeeds.contains($0.feedKey) && !cancelling.contains($0.compositeKey) &&
                !pauseRequested.contains($0.compositeKey)
        }.prefix(slots)
        for job in pending {
            start(job)
        }
    }

    private func start(_ job: DownloadJobSnapshot) {
        let key = job.compositeKey
        guard inFlight[key] == nil else { return }
        let transferID = UUID()
        transferIDs[key] = transferID
        let task = Task { @MainActor in
            defer {
                self.liveProgress[key] = nil
                self.lastProgressUpdate[key] = nil
                self.transferIDs[key] = nil
                self.inFlight[key] = nil
                self.pumpQueue()
            }
            await self.run(job, transferID: transferID)
        }
        inFlight[key] = task
    }

    private func run(_ job: DownloadJobSnapshot, transferID: UUID) async {
        let key = job.compositeKey
        guard let url = URL(string: job.enclosureURL) else {
            try? await store.upsertJob(
                DownloadJobSnapshot(
                    feedKey: job.feedKey,
                    episodeKey: job.episodeKey,
                    title: job.title,
                    enclosureURL: job.enclosureURL,
                    status: .failed,
                    progress: job.progress,
                    errorMessage: "Invalid enclosure URL"
                )
            )
            await reloadSnapshots()
            return
        }

        try? await store.upsertJob(
            DownloadJobSnapshot(
                feedKey: job.feedKey,
                episodeKey: job.episodeKey,
                title: job.title,
                enclosureURL: job.enclosureURL,
                status: .downloading,
                progress: job.progress
            )
        )
        await reloadSnapshots()

        let destination = files.temporaryURL(feedKey: job.feedKey, episodeKey: job.episodeKey)
        let resumeData = try? await store.fetchResumeData(feedKey: job.feedKey, episodeKey: job.episodeKey)

        do {
            let result = try await transport.download(
                from: url,
                destination: destination,
                resumeData: resumeData
            ) { [weak self] progress in
                Task { @MainActor in
                    guard let self, self.transferIDs[key] == transferID,
                          self.inFlight[key]?.isCancelled == false else { return }
                    self.updateProgress(progress, for: key)
                }
            }

            transferIDs[key] = nil
            if Task.isCancelled && !pauseRequested.contains(key) { return }
            // A finished file has no resume data. Pausing after the bytes landed
            // keeps the file; only a mid-transfer pause (resume data present) stays paused.
            let pauseWon = pauseRequested.contains(key) && result.resumeData != nil
            if pauseWon {
                pauseRequested.remove(key)
                try? await store.upsertJob(
                    DownloadJobSnapshot(
                        feedKey: job.feedKey,
                        episodeKey: job.episodeKey,
                        title: job.title,
                        enclosureURL: job.enclosureURL,
                        status: .paused,
                        progress: liveProgress[key] ?? job.progress
                    ),
                    resumeData: result.resumeData
                )
                await reloadSnapshots()
                return
            }
            pauseRequested.remove(key)

            let committed = try files.commitTemporary(
                feedKey: job.feedKey,
                episodeKey: job.episodeKey,
                from: result.temporaryFileURL
            )
            try await store.upsertAsset(
                DownloadAssetSnapshot(
                    feedKey: job.feedKey,
                    episodeKey: job.episodeKey,
                    title: job.title,
                    enclosureURL: job.enclosureURL,
                    relativePath: committed.relativePath,
                    byteSize: committed.byteSize,
                    isValid: true
                )
            )
            try await store.deleteJob(feedKey: job.feedKey, episodeKey: job.episodeKey)
            await reloadSnapshots()
        } catch DownloadTransportError.cancelled {
            if pauseRequested.contains(key) {
                pauseRequested.remove(key)
                try? await store.upsertJob(
                    DownloadJobSnapshot(
                        feedKey: job.feedKey,
                        episodeKey: job.episodeKey,
                        title: job.title,
                        enclosureURL: job.enclosureURL,
                        status: .paused,
                        progress: liveProgress[key] ?? job.progress
                    )
                )
            }
            await reloadSnapshots()
        } catch let carry as DownloadResumeCarryError {
            if pauseRequested.contains(key) {
                pauseRequested.remove(key)
                try? await store.upsertJob(
                    DownloadJobSnapshot(
                        feedKey: job.feedKey,
                        episodeKey: job.episodeKey,
                        title: job.title,
                        enclosureURL: job.enclosureURL,
                        status: .paused,
                        progress: liveProgress[key] ?? job.progress
                    ),
                    resumeData: carry.resumeData
                )
            }
            await reloadSnapshots()
        } catch DownloadTransportError.resumeInvalid {
            guard !cancelling.contains(key), !Task.isCancelled else { return }
            lastErrorMessage = "Resume data expired; retrying from scratch."
            files.removeTemporary(feedKey: job.feedKey, episodeKey: job.episodeKey)
            try? await store.upsertJob(
                DownloadJobSnapshot(
                    feedKey: job.feedKey,
                    episodeKey: job.episodeKey,
                    title: job.title,
                    enclosureURL: job.enclosureURL,
                    status: .pending,
                    progress: 0,
                    errorMessage: lastErrorMessage
                ),
                resumeData: Data()
            )
            await reloadSnapshots()
        } catch DownloadFileStoreError.spaceInsufficient {
            lastErrorMessage = "Not enough disk space."
            try? await store.upsertJob(
                DownloadJobSnapshot(
                    feedKey: job.feedKey,
                    episodeKey: job.episodeKey,
                    title: job.title,
                    enclosureURL: job.enclosureURL,
                    status: .failed,
                    progress: liveProgress[key] ?? job.progress,
                    errorMessage: lastErrorMessage
                )
            )
            await reloadSnapshots()
        } catch {
            lastErrorMessage = String(describing: error)
            try? await store.upsertJob(
                DownloadJobSnapshot(
                    feedKey: job.feedKey,
                    episodeKey: job.episodeKey,
                    title: job.title,
                    enclosureURL: job.enclosureURL,
                    status: .failed,
                    progress: liveProgress[key] ?? job.progress,
                    errorMessage: lastErrorMessage
                )
            )
            await reloadSnapshots()
        }
    }

    private func updateProgress(_ progress: Double, for key: String) {
        let progress = min(max(progress, liveProgress[key] ?? 0), 1)
        liveProgress[key] = progress
        let now = ProcessInfo.processInfo.systemUptime
        guard now - (lastProgressUpdate[key] ?? -.infinity) >= 0.25 || progress == 1,
              let index = jobs.firstIndex(where: { $0.compositeKey == key && $0.status == .downloading })
        else { return }
        lastProgressUpdate[key] = now
        let job = jobs[index]
        jobs[index] = withProgress(job, progress)
    }

    private func withProgress(_ job: DownloadJobSnapshot, _ progress: Double) -> DownloadJobSnapshot {
        DownloadJobSnapshot(
            feedKey: job.feedKey, episodeKey: job.episodeKey, title: job.title, enclosureURL: job.enclosureURL,
            status: job.status, progress: progress, errorMessage: job.errorMessage, updatedAt: job.updatedAt
        )
    }

    func reloadSnapshots() async {
        let persistedJobs = try? await store.listJobs()
        let persistedAssets = try? await store.listAssets()
        if let persistedJobs {
            jobs = persistedJobs.map { job in
                guard job.status == .downloading, let progress = liveProgress[job.compositeKey] else { return job }
                return withProgress(job, progress)
            }
        }
        if let persistedAssets, assets != persistedAssets {
            assets = persistedAssets
            assetRevision &+= 1
        }
        revision &+= 1
    }
}
