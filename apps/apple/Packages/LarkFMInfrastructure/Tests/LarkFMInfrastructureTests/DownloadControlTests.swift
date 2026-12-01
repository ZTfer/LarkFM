import Foundation
import Testing
import LarkFMCore
@testable import LarkFMInfrastructure

/// Switchable transport for pause/fail/retry scenarios.
final class SwitchableDownloadTransport: DownloadTransporting, @unchecked Sendable {
    enum Mode: Sendable {
        case hang
        case hangCarryingResume(Data)
        case script(ScriptedDownloadTransport.Script)
    }

    private let lock = NSLock()
    private var mode: Mode
    private var downloadStarted = false
    private var startedContinuations: [CheckedContinuation<Void, Never>] = []

    init(mode: Mode) {
        self.mode = mode
    }

    func setMode(_ mode: Mode) {
        lock.lock()
        self.mode = mode
        lock.unlock()
    }

    func resetStartedFlag() {
        lock.lock()
        downloadStarted = false
        lock.unlock()
    }

    func waitUntilStarted() async {
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            lock.lock()
            if downloadStarted {
                lock.unlock()
                cont.resume()
                return
            }
            startedContinuations.append(cont)
            lock.unlock()
        }
    }

    private func signalStarted() {
        lock.lock()
        downloadStarted = true
        let pending = startedContinuations
        startedContinuations = []
        lock.unlock()
        for cont in pending {
            cont.resume()
        }
    }

    func download(
        from url: URL,
        destination: URL,
        resumeData: Data?,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws -> DownloadTransportResult {
        let current: Mode = {
            lock.lock()
            defer { lock.unlock() }
            return mode
        }()
        signalStarted()
        switch current {
        case .hang:
            while !Task.isCancelled {
                do {
                    try await Task.sleep(nanoseconds: 20_000_000)
                } catch is CancellationError {
                    throw DownloadTransportError.cancelled
                }
            }
            throw DownloadTransportError.cancelled
        case .hangCarryingResume(let resume):
            while !Task.isCancelled {
                do {
                    try await Task.sleep(nanoseconds: 20_000_000)
                } catch is CancellationError {
                    throw DownloadResumeCarryError(
                        resumeData: resume,
                        underlying: DownloadTransportError.cancelled
                    )
                }
            }
            throw DownloadResumeCarryError(
                resumeData: resume,
                underlying: DownloadTransportError.cancelled
            )
        case .script(let script):
            return try await ScriptedDownloadTransport(script: script).download(
                from: url,
                destination: destination,
                resumeData: resumeData,
                progress: progress
            )
        }
    }
}

@Suite(.serialized)
struct DownloadControlTests {
    @MainActor
    private func seedAssets(
        feed: FeedKey,
        keys: [String],
        coordinator: DownloadCoordinator,
        downloadStore: DownloadStore
    ) async throws {
        for key in keys {
            let episode = EpisodeKey(rawValue: key, source: .guid)
            _ = await coordinator.enqueue(
                feedKey: feed,
                episodeKey: episode,
                title: key,
                enclosureURL: "https://cdn.example.com/\(key).mp3"
            )
        }
        try await waitUntilThrowing(timeout: 2) {
            let assetsReady = (try? await downloadStore.listAssets().filter(\.isValid).count) == keys.count
            let storeJobsEmpty = (try? await downloadStore.listJobs().isEmpty) == true
            return assetsReady && storeJobsEmpty && coordinator.jobs.isEmpty
        }
    }

    @Test @MainActor func concurrentSelectionsReportOneQueuedEpisodeAndRejectInvalidAudio() async throws {
        let store = try PersistenceStore.open(PersistenceStoreConfiguration(inMemory: true))
        let files = try DownloadFileStore.temporaryRoot()
        let transport = SwitchableDownloadTransport(mode: .hang)
        let coordinator = DownloadCoordinator(store: store.makeDownloadRepository(), files: files, transport: transport)
        let feed = FeedKey(rawValue: "download-selection")
        let episode = EpisodeSnapshot(
            feedKey: feed, episodeKey: EpisodeKey(rawValue: "valid", source: .guid),
            title: "Valid", enclosureURL: "https://example.test/valid.mp3"
        )
        let invalid = EpisodeSnapshot(
            feedKey: feed, episodeKey: EpisodeKey(rawValue: "invalid", source: .guid),
            title: "Invalid", enclosureURL: "no-host-or-scheme"
        )

        async let first = coordinator.enqueueBatch([episode, invalid])
        async let second = coordinator.enqueueBatch([episode])
        let (a, b) = await (first, second)
        #expect(a.added + b.added == 1)
        #expect(a.alreadyPresent + b.alreadyPresent == 1)
        #expect(a.failed == 1)
        #expect(b.failed == 0)
        await coordinator.cancel(feedKey: feed, episodeKey: episode.episodeKey)
    }

    @Test @MainActor func pauseThenResumeCompletesDownload() async throws {
        let configuration = PersistenceStoreConfiguration(inMemory: true)
        let store = try PersistenceStore.open(configuration)
        let downloadStore = store.makeDownloadRepository()
        let files = try DownloadFileStore.temporaryRoot()
        let transport = SwitchableDownloadTransport(mode: .hang)
        let coordinator = DownloadCoordinator(
            store: downloadStore,
            files: files,
            transport: transport
        )

        let feed = FeedKey(rawValue: "feed-pause-\(UUID().uuidString)")
        let episode = EpisodeKey(rawValue: "ep-pause", source: .guid)
        transport.resetStartedFlag()
        #expect(await coordinator.enqueue(
            feedKey: feed,
            episodeKey: episode,
            title: "Pause Me",
            enclosureURL: "https://cdn.example.com/pause.mp3"
        ))

        await transport.waitUntilStarted()
        try await waitUntilThrowing(timeout: 2) {
            (try? await downloadStore.fetchJob(feedKey: feed, episodeKey: episode)?.status) == .downloading
        }

        await coordinator.pause(feedKey: feed, episodeKey: episode)
        try await waitUntilThrowing(timeout: 2) {
            (try? await downloadStore.fetchJob(feedKey: feed, episodeKey: episode)?.status) == .paused
        }

        transport.setMode(.script(.succeed(Data("resumed-audio".utf8))))
        await coordinator.resume(feedKey: feed, episodeKey: episode)
        try await waitUntilThrowing(timeout: 2) {
            (try? await downloadStore.fetchAsset(feedKey: feed, episodeKey: episode)?.isValid) == true
        }
        #expect((try await downloadStore.listJobs()).isEmpty)
    }

    @Test @MainActor func pendingDownloadStaysPausedAfterAFreeSlot() async throws {
        let library = try PersistenceStore.open(PersistenceStoreConfiguration(inMemory: true))
        let store = library.makeDownloadRepository()
        let files = try DownloadFileStore.temporaryRoot()
        let transport = SwitchableDownloadTransport(mode: .hang)
        let coordinator = DownloadCoordinator(store: store, files: files, transport: transport)
        let feed = FeedKey(rawValue: "queued-pause")
        let keys = ["first", "second", "waiting"].map { EpisodeKey(rawValue: $0, source: .guid) }
        for key in keys {
            #expect(await coordinator.enqueue(feedKey: feed, episodeKey: key, title: key.rawValue,
                                              enclosureURL: "https://example.test/\(key.rawValue).mp3"))
        }
        try await waitUntilThrowing(timeout: 2) {
            (try? await store.listJobs().filter { $0.status == .downloading }.count) == 2
        }
        #expect(try await store.fetchJob(feedKey: feed, episodeKey: keys[2])?.status == .pending)
        await coordinator.pause(feedKey: feed, episodeKey: keys[2])
        await coordinator.cancel(feedKey: feed, episodeKey: keys[0])
        #expect(try await store.fetchJob(feedKey: feed, episodeKey: keys[2])?.status == .paused)

        await coordinator.resume(feedKey: feed, episodeKey: keys[2])
        try await waitUntilThrowing(timeout: 2) {
            (try? await store.fetchJob(feedKey: feed, episodeKey: keys[2])?.status) == .downloading
        }
        await coordinator.cancel(feedKey: feed, episodeKey: keys[1])
        await coordinator.cancel(feedKey: feed, episodeKey: keys[2])
    }

    @Test @MainActor func pausePreservesResumeDataAndResumeUsesIt() async throws {
        let store = try PersistenceStore.open(PersistenceStoreConfiguration(inMemory: true))
        let downloadStore = store.makeDownloadRepository()
        let files = try DownloadFileStore.temporaryRoot()
        let resumeBlob = Data("resume-blob".utf8)
        let transport = SwitchableDownloadTransport(mode: .hangCarryingResume(resumeBlob))
        let coordinator = DownloadCoordinator(
            store: downloadStore,
            files: files,
            transport: transport
        )

        let feed = FeedKey(rawValue: "feed-resume-\(UUID().uuidString)")
        let episode = EpisodeKey(rawValue: "ep-resume", source: .guid)
        transport.resetStartedFlag()
        #expect(await coordinator.enqueue(
            feedKey: feed,
            episodeKey: episode,
            title: "Resume Me",
            enclosureURL: "https://cdn.example.com/resume.mp3"
        ))

        await transport.waitUntilStarted()
        try await waitUntilThrowing(timeout: 2) {
            (try? await downloadStore.fetchJob(feedKey: feed, episodeKey: episode)?.status) == .downloading
        }

        await coordinator.pause(feedKey: feed, episodeKey: episode)
        try await waitUntilThrowing(timeout: 2) {
            (try? await downloadStore.fetchJob(feedKey: feed, episodeKey: episode)?.status) == .paused
        }
        #expect(try await downloadStore.fetchResumeData(feedKey: feed, episodeKey: episode) == resumeBlob)

        // resumeThenSucceed throws resumeInvalid unless resumeData is actually passed through.
        transport.setMode(.script(.resumeThenSucceed(Data("complete-audio".utf8))))
        await coordinator.resume(feedKey: feed, episodeKey: episode)
        try await waitUntilThrowing(timeout: 2) {
            (try? await downloadStore.fetchAsset(feedKey: feed, episodeKey: episode)?.isValid) == true
        }
    }

    @Test @MainActor func cancelRemovesJobWhileDownloading() async throws {
        let configuration = PersistenceStoreConfiguration(inMemory: true)
        let store = try PersistenceStore.open(configuration)
        let downloadStore = store.makeDownloadRepository()
        let files = try DownloadFileStore.temporaryRoot()
        let transport = SwitchableDownloadTransport(mode: .hang)
        let coordinator = DownloadCoordinator(
            store: downloadStore,
            files: files,
            transport: transport
        )

        let feed = FeedKey(rawValue: "feed-cancel-\(UUID().uuidString)")
        let episode = EpisodeKey(rawValue: "ep-cancel", source: .guid)
        transport.resetStartedFlag()
        #expect(await coordinator.enqueue(
            feedKey: feed,
            episodeKey: episode,
            title: "Cancel Me",
            enclosureURL: "https://cdn.example.com/cancel.mp3"
        ))

        await transport.waitUntilStarted()
        await coordinator.cancel(feedKey: feed, episodeKey: episode)
        try await waitUntilThrowing(timeout: 2) {
            (try? await downloadStore.fetchJob(feedKey: feed, episodeKey: episode)) == nil
        }
        #expect((try await downloadStore.listAssets()).isEmpty)
    }

    @Test @MainActor func failedDownloadRetrySucceeds() async throws {
        let configuration = PersistenceStoreConfiguration(inMemory: true)
        let store = try PersistenceStore.open(configuration)
        let downloadStore = store.makeDownloadRepository()
        let files = try DownloadFileStore.temporaryRoot()
        let transport = SwitchableDownloadTransport(mode: .script(.fail(.network("boom"))))
        let coordinator = DownloadCoordinator(
            store: downloadStore,
            files: files,
            transport: transport
        )

        let feed = FeedKey(rawValue: "feed-retry-\(UUID().uuidString)")
        let episode = EpisodeKey(rawValue: "ep-retry", source: .guid)
        #expect(await coordinator.enqueue(
            feedKey: feed,
            episodeKey: episode,
            title: "Retry Me",
            enclosureURL: "https://cdn.example.com/retry.mp3"
        ))

        try await waitUntilThrowing(timeout: 2) {
            (try? await downloadStore.fetchJob(feedKey: feed, episodeKey: episode)?.status) == .failed
        }

        transport.setMode(.script(.succeed(Data("ok".utf8))))
        await coordinator.retry(feedKey: feed, episodeKey: episode)
        try await waitUntilThrowing(timeout: 2) {
            (try? await downloadStore.fetchAsset(feedKey: feed, episodeKey: episode)?.isValid) == true
        }
    }

    @Test @MainActor func cleanupEpisodeScopeRemovesOnlyTarget() async throws {
        let store = try PersistenceStore.open(PersistenceStoreConfiguration(inMemory: true))
        let downloadStore = store.makeDownloadRepository()
        let files = try DownloadFileStore.temporaryRoot()
        let coordinator = DownloadCoordinator(
            store: downloadStore,
            files: files,
            transport: ScriptedDownloadTransport(script: .succeed(Data("a".utf8)))
        )
        let feed = FeedKey(rawValue: "feed-ep-clean-\(UUID().uuidString)")
        try await seedAssets(feed: feed, keys: ["keep", "drop"], coordinator: coordinator, downloadStore: downloadStore)

        let cleanup = CleanupService(
            downloads: coordinator,
            store: downloadStore,
            files: files,
            episodeState: { nil },
            currentPlayback: { nil },
            subscriptionEpisodes: { _ in [] }
        )
        let report = await cleanup.perform(
            .episode(feedKey: feed, episodeKey: EpisodeKey(rawValue: "drop", source: .guid))
        )
        #expect(report.removedFiles == 1)
        let remaining = Set(try await downloadStore.listAssets().filter(\.isValid).map(\.episodeKey.rawValue))
        #expect(remaining == Set(["keep"]))
    }

    @Test @MainActor func cleanupKeepNewestPreservesNewestEpisodes() async throws {
        let store = try PersistenceStore.open(PersistenceStoreConfiguration(inMemory: true))
        let downloadStore = store.makeDownloadRepository()
        let files = try DownloadFileStore.temporaryRoot()
        let coordinator = DownloadCoordinator(
            store: downloadStore,
            files: files,
            transport: ScriptedDownloadTransport(script: .succeed(Data("b".utf8)))
        )
        let feed = FeedKey(rawValue: "feed-keep-newest-\(UUID().uuidString)")
        try await seedAssets(
            feed: feed,
            keys: ["old", "mid", "new"],
            coordinator: coordinator,
            downloadStore: downloadStore
        )

        let episodes = [
            EpisodeSnapshot(
                feedKey: feed,
                episodeKey: EpisodeKey(rawValue: "old", source: .guid),
                title: "old",
                pubDate: Date(timeIntervalSince1970: 1_000),
                enclosureURL: "https://cdn.example.com/old.mp3"
            ),
            EpisodeSnapshot(
                feedKey: feed,
                episodeKey: EpisodeKey(rawValue: "mid", source: .guid),
                title: "mid",
                pubDate: Date(timeIntervalSince1970: 2_000),
                enclosureURL: "https://cdn.example.com/mid.mp3"
            ),
            EpisodeSnapshot(
                feedKey: feed,
                episodeKey: EpisodeKey(rawValue: "new", source: .guid),
                title: "new",
                pubDate: Date(timeIntervalSince1970: 3_000),
                enclosureURL: "https://cdn.example.com/new.mp3"
            ),
        ]

        let cleanup = CleanupService(
            downloads: coordinator,
            store: downloadStore,
            files: files,
            episodeState: { nil },
            currentPlayback: { nil },
            subscriptionEpisodes: { _ in episodes }
        )
        let estimate = await cleanup.estimate(.keepNewest(feedKey: feed, count: 2))
        #expect(estimate.candidateCount == 1)
        let report = await cleanup.perform(.keepNewest(feedKey: feed, count: 2))
        #expect(report.removedFiles == 1)
        let remaining = Set(try await downloadStore.listAssets().filter(\.isValid).map(\.episodeKey.rawValue))
        #expect(remaining == Set(["mid", "new"]))
    }

    @Test @MainActor func cleanupGlobalPlayedDownloadsRemovesCompletedOnly() async throws {
        let store = try PersistenceStore.open(PersistenceStoreConfiguration(inMemory: true))
        let downloadStore = store.makeDownloadRepository()
        let stateRepo = store.makeEpisodeStateRepository()
        let files = try DownloadFileStore.temporaryRoot()
        let coordinator = DownloadCoordinator(
            store: downloadStore,
            files: files,
            transport: ScriptedDownloadTransport(script: .succeed(Data("c".utf8)))
        )
        let feed = FeedKey(rawValue: "feed-played-\(UUID().uuidString)")
        try await seedAssets(
            feed: feed,
            keys: ["played", "unplayed"],
            coordinator: coordinator,
            downloadStore: downloadStore
        )

        try await stateRepo.upsertProgress(
            EpisodeStateSnapshot(
                feedKey: feed,
                episodeKey: EpisodeKey(rawValue: "played", source: .guid),
                positionMs: 1_000,
                isCompleted: true,
                title: "played",
                enclosureURL: "https://cdn.example.com/played.mp3"
            )
        )
        try await stateRepo.upsertProgress(
            EpisodeStateSnapshot(
                feedKey: feed,
                episodeKey: EpisodeKey(rawValue: "unplayed", source: .guid),
                positionMs: 100,
                isCompleted: false,
                title: "unplayed",
                enclosureURL: "https://cdn.example.com/unplayed.mp3"
            )
        )

        let cleanup = CleanupService(
            downloads: coordinator,
            store: downloadStore,
            files: files,
            episodeState: { stateRepo },
            currentPlayback: { nil },
            subscriptionEpisodes: { _ in [] }
        )
        let report = await cleanup.perform(.globalPlayedDownloads)
        #expect(report.removedFiles == 1)
        let remaining = Set(try await downloadStore.listAssets().filter(\.isValid).map(\.episodeKey.rawValue))
        #expect(remaining == Set(["unplayed"]))
    }

    @Test @MainActor func reconcileOnLaunchPausesJobsAndInvalidatesMissingFiles() async throws {
        let store = try PersistenceStore.open(PersistenceStoreConfiguration(inMemory: true))
        let downloadStore = store.makeDownloadRepository()
        let files = try DownloadFileStore.temporaryRoot()
        let feed = try FeedKey.fromRawURLString("https://example.com/reconcile.xml")
        let episode = EpisodeKey(rawValue: "ep-reconcile", source: .guid)
        try await downloadStore.upsertJob(
            DownloadJobSnapshot(
                feedKey: feed,
                episodeKey: episode,
                title: "Partial",
                enclosureURL: "https://cdn.example.com/partial.mp3",
                status: .downloading,
                progress: 0.4
            )
        )
        try await downloadStore.upsertAsset(
            DownloadAssetSnapshot(
                feedKey: feed,
                episodeKey: episode,
                title: "Partial",
                enclosureURL: "https://cdn.example.com/partial.mp3",
                relativePath: "missing.audio",
                byteSize: 12,
                isValid: true
            )
        )
        let partialName = DownloadFileNaming.temporaryRelativePath(feedKey: feed, episodeKey: episode)
        try Data("partial".utf8).write(to: files.absoluteURL(relativePath: partialName))
        try Data("orphan".utf8).write(to: files.absoluteURL(relativePath: "orphan.partial"))

        let coordinator = DownloadCoordinator(
            store: downloadStore,
            files: files,
            transport: ScriptedDownloadTransport(script: .succeed(Data()))
        )
        await coordinator.reconcileOnLaunch()

        let job = try await downloadStore.fetchJob(feedKey: feed, episodeKey: episode)
        #expect(job?.status == .paused)
        let asset = try #require(try await downloadStore.listAssets().first)
        #expect(asset.isValid == false)
        #expect(files.fileExists(relativePath: partialName))
        #expect(files.fileExists(relativePath: "orphan.partial") == false)
    }
}

@MainActor
func waitUntilThrowing(timeout: TimeInterval, condition: @escaping @MainActor () async -> Bool) async throws {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if await condition() { return }
        try await Task.sleep(nanoseconds: 20_000_000)
    }
    struct Timeout: Error {}
    throw Timeout()
}
