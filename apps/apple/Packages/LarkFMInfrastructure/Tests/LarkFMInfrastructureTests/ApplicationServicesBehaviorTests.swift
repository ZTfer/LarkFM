import Foundation
import Testing
@testable import LarkFMCore
@testable import LarkFMInfrastructure

@Suite(.serialized)
@MainActor
struct ApplicationServicesBehaviorTests {
    private func makeServices(
        auth: FakeAuthClient = FakeAuthClient(),
        payload: Data = Data("audio".utf8),
        fetcher: (any FeedFetching)? = nil,
        playbackEngine: FakePlaybackEngine? = nil
    ) throws -> (ApplicationServices, FakeAuthClient, DownloadFileStore) {
        let files = try DownloadFileStore.temporaryRoot()
        let services = ApplicationServices(
            configurationFactory: { PersistenceStoreConfiguration(inMemory: true) },
            playbackEngineFactory: { playbackEngine.map { $0 as any PlaybackEngine } ?? AVPlayerEngine() },
            fetcherFactory: { fetcher ?? URLSessionFeedFetcher() },
            downloadTransportFactory: { ScriptedDownloadTransport(script: .succeed(payload)) },
            fileStoreFactory: { files },
            authFactory: { auth }
        )
        services.bootstrap()
        guard case .ready = services.phase else {
            Issue.record("services not ready")
            struct NotReady: Error {}
            throw NotReady()
        }
        return (services, auth, files)
    }

    @Test func scopedLibrariesKeepGuestAndAccountsApartAcrossReopen() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("LarkFM-Profiles-" + UUID().uuidString, isDirectory: true)
        let config = SupabaseConfig(url: "https://profiles.example.test", anonKey: "")
        let services = ApplicationServices(
            isolatesCloudLibraries: true,
            configurationFactory: {
                PersistenceStoreConfiguration(storeURL: root.appendingPathComponent("library.store"))
            },
            playbackEngineFactory: { FakePlaybackEngine() },
            fileStoreFactory: { try DownloadFileStore(rootURL: root.appendingPathComponent("audio")) }
        )
        let auth = FakeAuthClient()
        auth.isConfigured = false
        let first = AuthSession(userID: "A", email: "a@example.test", accessToken: "a")
        let second = AuthSession(userID: "B", email: "b@example.test", accessToken: "b")
        services.openProfile(auth: auth, config: config, session: nil)
        let guest = try await seedSubscribedEpisode(services, host: "guest-profile.test", guid: "g")
        let guestAudio = try #require(services.downloadFileStore?.rootURL)

        await services.stopCurrentLibrary()
        services.openProfile(auth: auth, config: config, session: first)
        #expect(try await services.subscriptionRepository?.listSubscriptions().isEmpty == true)
        let episode = try await seedSubscribedEpisode(services, host: "first-profile.test", guid: "a")
        await services.addToEnd(episode)
        try await waitUntil(timeout: 2) { (services.downloadCoordinator?.revision ?? 0) >= 2 }
        let firstAudio = try #require(services.downloadFileStore?.rootURL)
        #expect(firstAudio != guestAudio)
        let offline = Data("account A audio".utf8)
        let filename = DownloadFileNaming.relativePath(feedKey: episode.feedKey, episodeKey: episode.episodeKey)
        try offline.write(to: firstAudio.appendingPathComponent(filename))
        let assetStore = try #require(services.store?.makeDownloadRepository())
        try await assetStore.upsertAsset(DownloadAssetSnapshot(
            feedKey: episode.feedKey, episodeKey: episode.episodeKey, title: episode.title,
            enclosureURL: try #require(episode.enclosureURL), relativePath: filename,
            byteSize: Int64(offline.count), isValid: true
        ))

        await services.stopCurrentLibrary()
        services.openProfile(auth: auth, config: config, session: second)
        #expect(try await services.queueRepository?.listQueue().isEmpty == true)
        #expect(try await services.subscriptionRepository?.listSubscriptions().isEmpty == true)
        let secondAudio = try #require(services.downloadFileStore?.rootURL)
        #expect(secondAudio != firstAudio)
        #expect(!FileManager.default.fileExists(atPath: secondAudio.appendingPathComponent(filename).path))

        await services.stopCurrentLibrary()
        services.openProfile(auth: auth, config: config, session: nil)
        #expect(try await services.subscriptionRepository?.fetchSubscription(feedKey: guest.feedKey) != nil)
        #expect(try await services.subscriptionRepository?.fetchSubscription(feedKey: episode.feedKey) == nil)

        await services.stopCurrentLibrary()
        services.openProfile(auth: auth, config: config, session: first)
        #expect(services.downloadFileStore?.rootURL == firstAudio)
        let reopenedAudio = try #require(services.downloadFileStore?.rootURL)
        #expect(try Data(contentsOf: reopenedAudio.appendingPathComponent(filename)) == offline)
        #expect(try await services.queueRepository?.listQueue().map(\.episodeKey) == [episode.episodeKey])
        await services.stopCurrentLibrary()
    }

    @Test func unsubscribeKeepsPersonalLibraryAndOfflinePlaybackUsesTheDownload() async throws {
        let engine = FakePlaybackEngine()
        let (services, _, files) = try makeServices(playbackEngine: engine)
        let episode = try await seedSubscribedEpisode(services, host: "unsubscribe.test", guid: "keep")
        let remote = try #require(episode.enclosureURL)
        let states = try #require(services.episodeStateRepository)
        let history = try #require(services.historyRepository)
        let repo = try #require(services.subscriptionRepository)
        try await states.upsertProgress(EpisodeStateSnapshot(
            feedKey: episode.feedKey, episodeKey: episode.episodeKey,
            positionMs: 42_000, durationMs: 60_000, title: episode.title, enclosureURL: remote
        ))
        try await history.upsertHistory(ListeningHistorySnapshot(
            feedKey: episode.feedKey, episodeKey: episode.episodeKey,
            title: episode.title, enclosureURL: remote, lastListenedAt: Date()
        ))
        await services.addToEnd(episode)
        try await services.favoriteRepository?.addFavorite(FavoriteSnapshot(
            feedKey: episode.feedKey, episodeKey: episode.episodeKey,
            title: episode.title, enclosureURL: remote
        ))
        let filename = DownloadFileNaming.relativePath(feedKey: episode.feedKey, episodeKey: episode.episodeKey)
        let file = files.absoluteURL(relativePath: filename)
        let data = Data("local audio".utf8)
        try data.write(to: file)
        let asset = DownloadAssetSnapshot(
            feedKey: episode.feedKey, episodeKey: episode.episodeKey, title: episode.title,
            enclosureURL: remote, relativePath: filename, byteSize: Int64(data.count), isValid: true
        )
        let downloadStore = try #require(services.store?.makeDownloadRepository())
        try await downloadStore.upsertAsset(asset)

        #expect(try await services.latestEpisodes(limit: 10, offset: 0).map(\.id) == [episode.id])
        _ = try await repo.updateAutoDownload(feedKey: episode.feedKey, enabled: true, limit: .three)
        try await services.cancelSubscription(feedKey: episode.feedKey)
        #expect(try await repo.fetchSubscription(feedKey: episode.feedKey)?.status == .cancelled)
        #expect(try await services.latestEpisodes(limit: 10, offset: 0).isEmpty)
        #expect(try await states.listResumableStates(limit: 10, offset: 0).map(\.id) == [episode.compositeKey])
        #expect(try await history.listHistory(limit: 10).map(\.id) == [episode.compositeKey])
        #expect(try await services.queueRepository?.listQueue().map(\.id) == [episode.compositeKey])
        #expect(try await services.favoriteRepository?.listFavorites().map(\.id) == [episode.compositeKey])

        #expect(await services.playDownloaded(asset))
        await services.playback?.waitForPendingCommands()
        #expect(engine.loadedURLs == [file])
        #expect(engine.positionMs == 42_000)
        #expect(try await states.fetchState(feedKey: episode.feedKey, episodeKey: episode.episodeKey)?.enclosureURL == remote)

        let protected = await services.removeEpisodeDownload(episode)
        #expect(protected.skippedProtected == 1)
        #expect(protected.removedFiles == 0)
        #expect(FileManager.default.fileExists(atPath: file.path))
        services.playback?.stopAndClear(checksCompletion: false)
        await services.playback?.waitForPendingCommands()
        let removed = await services.removeEpisodeDownload(episode)
        #expect(removed.removedFiles == 1)
        #expect(!FileManager.default.fileExists(atPath: file.path))

        let updated = try await repo.updateAutoDownload(feedKey: episode.feedKey, enabled: false, limit: .three)
        #expect(updated.status == .cancelled)
        let restored = try await repo.resubscribe(feedKey: episode.feedKey)
        #expect(!restored.autoDownloadEnabled)
        #expect(restored.autoDownloadLimit == .three)
    }

    @Test func storageSwitchesPausedStreamToDownloadedAudioAtCurrentPosition() async throws {
        let engine = FakePlaybackEngine()
        let (services, _, files) = try makeServices(playbackEngine: engine)
        defer { try? FileManager.default.removeItem(at: files.rootURL) }
        try await waitUntil(timeout: 2) { services.downloadRevision > 0 }
        let episode = try await seedSubscribedEpisode(services, host: "storage.test", guid: "stream")
        let player = try #require(services.playback)
        await services.playEpisode(episode)
        await player.waitForPendingCommands()
        engine.positionMs = 12_300
        player.pause()
        await player.waitForPendingCommands()
        #expect(player.status == .paused)
        #expect(engine.loadedURLs.first?.isFileURL == false)

        await services.download(episode)
        try await waitUntil(timeout: 2) { services.downloadCoordinator?.assets.first?.isValid == true }
        let asset = try #require(services.downloadCoordinator?.assets.first)
        let path = try #require(asset.relativePath)
        #expect(await services.toggleDownloadedPlayback(asset))
        await player.waitForPendingCommands()
        #expect(engine.loadedURLs.last == files.absoluteURL(relativePath: path))
        #expect(engine.positionMs == 12_300)
        #expect(player.status == .playing)
        #expect(await services.toggleDownloadedPlayback(asset))
        await player.waitForPendingCommands()
        #expect(player.status == .paused)
        #expect(await services.toggleDownloadedPlayback(asset))
        await player.waitForPendingCommands()
        #expect(player.status == .playing)
        #expect(engine.loadedURLs.count == 2)
    }

    @Test func movingQueuedEpisodeToFrontKeepsActivePlayback() async throws {
        let engine = FakePlaybackEngine()
        let (services, _, _) = try makeServices(playbackEngine: engine)
        let current = try await seedSubscribedEpisode(services, host: "current.test", guid: "current")
        let next = try await seedSubscribedEpisode(services, host: "next.test", guid: "next")
        let later = try await seedSubscribedEpisode(services, host: "later.test", guid: "later")
        await services.playEpisode(current)
        await services.playback?.waitForPendingCommands()
        let session = try #require(services.playback?.sessionID)
        await services.addToEnd(next)
        await services.addToEnd(later)
        await services.playNext(later)

        #expect(services.playback?.sessionID == session)
        #expect(services.playback?.current?.id == current.compositeKey)
        #expect(engine.isPlaying)
        #expect(try await services.queueRepository?.listQueue().map(\.id) == [
            later.compositeKey, next.compositeKey
        ])
        services.playback?.continuousPlay = true
        engine.emitEnded()
        await services.playback?.waitForPendingCommands()
        #expect(services.playback?.current?.id == later.compositeKey)
    }

    @Test func cloudDisabledOpensGuestAndPreservesAccountOfflineFiles() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("LarkFM-LocalOnly-" + UUID().uuidString, isDirectory: true)
        let config = SupabaseConfig(url: "https://local-only.example.test", anonKey: "")
        let configuration: @Sendable () throws -> PersistenceStoreConfiguration = {
            PersistenceStoreConfiguration(storeURL: root.appendingPathComponent("library.store"))
        }
        let files: @Sendable () throws -> DownloadFileStore = {
            try DownloadFileStore(rootURL: root.appendingPathComponent("audio", isDirectory: true))
        }
        let enabled = ApplicationServices(
            isolatesCloudLibraries: true, configurationFactory: configuration,
            playbackEngineFactory: { FakePlaybackEngine() }, fileStoreFactory: files
        )
        let auth = FakeAuthClient()
        let account = AuthSession(userID: "account", email: "account@example.test", accessToken: "saved-token")
        enabled.openProfile(auth: auth, config: config, session: nil)
        let guest = try await seedSubscribedEpisode(enabled, host: "guest-only.test", guid: "guest")
        await enabled.stopCurrentLibrary()
        enabled.openProfile(auth: auth, config: config, session: account)
        let privateEpisode = try await seedSubscribedEpisode(enabled, host: "account-only.test", guid: "account")
        try await waitUntil(timeout: 2) { (enabled.downloadCoordinator?.revision ?? 0) >= 2 }
        let accountAudio = try #require(enabled.downloadFileStore?.rootURL)
        let offline = accountAudio.appendingPathComponent("offline-fixture")
        let bytes = Data("account audio".utf8)
        try bytes.write(to: offline)
        await enabled.stopCurrentLibrary()

        let disabled = ApplicationServices(
            isolatesCloudLibraries: true, cloudAccountsEnabled: false, configurationFactory: configuration,
            playbackEngineFactory: { FakePlaybackEngine() }, fileStoreFactory: files,
            authFactory: {
                Issue.record("Cloud-disabled bootstrap requested an auth client")
                return FakeAuthClient()
            }
        )
        disabled.bootstrap()
        try await waitUntil(timeout: 2) { disabled.phase == .ready }
        let localRepository = try #require(disabled.subscriptionRepository)
        #expect(disabled.libraryProfileID == "local")
        #expect(disabled.authClient == nil)
        #expect(disabled.syncEngine == nil)
        #expect(disabled.syncScheduler == nil)
        #expect(await disabled.syncNow().status == .skipped)
        await #expect(throws: SyncAuthError.notConfigured) {
            try await disabled.signInEmail(email: account.email, password: "unused")
        }
        #expect(try await localRepository.fetchSubscription(feedKey: guest.feedKey) != nil)
        #expect(try await localRepository.fetchSubscription(feedKey: privateEpisode.feedKey) == nil)
        #expect(try Data(contentsOf: offline) == bytes)
        await disabled.stopCurrentLibrary()
    }

    private func seedSubscribedEpisode(
        _ services: ApplicationServices,
        host: String,
        guid: String
    ) async throws -> EpisodeSnapshot {
        let repo = try #require(services.subscriptionRepository)
        let feedURL = URL(string: "https://\(host)/feed.xml")!
        let parsed = ParsedFeed(
            title: "Svc Show",
            link: nil,
            summary: "",
            author: nil,
            artworkURL: nil,
            episodes: [
                ParsedEpisode(
                    episodeKey: EpisodeKey.resolve(
                        guid: guid,
                        link: nil,
                        enclosureURL: "https://cdn.example/\(guid).mp3",
                        title: "Svc Ep",
                        pubDate: Date()
                    )!,
                    title: "Svc Ep",
                    guid: guid,
                    enclosureURL: "https://cdn.example/\(guid).mp3",
                    pubDate: Date(),
                    durationMs: 1_000
                ),
            ],
            skippedCount: 0
        )
        let sub = try await repo.confirmSubscribe(feedURL: feedURL, parsed: parsed)
        return try #require(
            try await repo.listEpisodes(feedKey: sub.feedKey, limit: 5, offset: 0).first
        )
    }

    @Test func toggleFavoriteDownloadsWhenPreferenceEnabled() async throws {
        DownloadPreferenceSettings.setDownloadOnFavorite(true)
        DownloadPreferenceSettings.setRemovePlayedDownloads(false)
        defer {
            DownloadPreferenceSettings.setDownloadOnFavorite(false)
            DownloadPreferenceSettings.setRemovePlayedDownloads(false)
        }

        let (services, _, _) = try makeServices()
        let episode = try await seedSubscribedEpisode(services, host: "fav-dl.test", guid: "g-fav-dl")
        await services.toggleFavorite(episode)

        let downloads = try #require(services.store?.makeDownloadRepository())
        try await waitUntil(timeout: 2) {
            if (try? await downloads.listAssets().first?.isValid) == true {
                return true
            }
            return (try? await downloads.fetchJob(
                feedKey: episode.feedKey,
                episodeKey: episode.episodeKey
            )) != nil
        }
        let isFav = try await services.favoriteRepository?.isFavorite(
            feedKey: episode.feedKey,
            episodeKey: episode.episodeKey
        )
        #expect(isFav == true)
    }

    @Test func markCompletedRemovesDownloadWhenPreferenceEnabled() async throws {
        DownloadPreferenceSettings.setRemovePlayedDownloads(true)
        defer { DownloadPreferenceSettings.setRemovePlayedDownloads(false) }

        let (services, _, _) = try makeServices()
        let episode = try await seedSubscribedEpisode(services, host: "rm-dl.test", guid: "g-rm-dl")
        await services.download(episode)
        let downloads = try #require(services.store?.makeDownloadRepository())
        try await waitUntil(timeout: 2) {
            (try? await downloads.listAssets().first?.isValid) == true
        }

        await services.markEpisode(episode, completed: true)
        try await waitUntil(timeout: 2) {
            let assets = (try? await downloads.listAssets().filter(\.isValid)) ?? []
            return assets.isEmpty
        }
        let remaining = try await downloads.listAssets().filter(\.isValid)
        #expect(remaining.isEmpty)
    }

    @Test func unfavoriteRecordsSyncTombstoneWhenCloudMapExists() async throws {
        let auth = FakeAuthClient()
        let (services, _, _) = try makeServices(auth: auth)
        services.syncScheduler?.stopPeriodic()
        _ = try await auth.signInEmail(email: "a@b.c", password: "x")

        let episode = try await seedSubscribedEpisode(services, host: "tomb.test", guid: "g-tomb")
        let syncStore = try #require(services.store?.makeSyncStore())
        try await syncStore.upsertEpisodeMap(
            CloudEpisodeMap(
                feedKey: episode.feedKey,
                episodeKey: episode.episodeKey,
                cloudEpisodeID: "ep-cloud-tomb",
                cloudPodcastID: "pod-cloud-tomb"
            )
        )

        await services.toggleFavorite(episode) // add
        await services.toggleFavorite(episode) // remove → tombstone

        let pending = try await syncStore.pendingTombstones(kind: .favorite, userID: "user-1")
        #expect(pending.contains("ep-cloud-tomb"))
    }

    @Test func removeFromQueueRecordsSyncTombstoneWhenCloudMapExists() async throws {
        let auth = FakeAuthClient()
        let (services, _, _) = try makeServices(auth: auth)
        services.syncScheduler?.stopPeriodic()
        _ = try await auth.signInEmail(email: "a@b.c", password: "x")

        let episode = try await seedSubscribedEpisode(services, host: "q-tomb.test", guid: "g-q-tomb")
        let syncStore = try #require(services.store?.makeSyncStore())
        try await syncStore.upsertEpisodeMap(
            CloudEpisodeMap(
                feedKey: episode.feedKey,
                episodeKey: episode.episodeKey,
                cloudEpisodeID: "ep-q-tomb",
                cloudPodcastID: "pod-q-tomb"
            )
        )
        await services.addToEnd(episode)
        await services.removeFromQueue(feedKey: episode.feedKey, episodeKey: episode.episodeKey)

        let pending = try await syncStore.pendingTombstones(kind: .queue, userID: "user-1")
        #expect(pending.contains("ep-q-tomb"))
    }

    @Test func deletePodcastRecordsSubscriptionQueueAndFavoriteTombstones() async throws {
        let auth = FakeAuthClient()
        let (services, _, _) = try makeServices(auth: auth)
        services.syncScheduler?.stopPeriodic()
        _ = try await auth.signInEmail(email: "a@b.c", password: "x")

        let episode = try await seedSubscribedEpisode(services, host: "del-tomb.test", guid: "g-del-tomb")
        let syncStore = try #require(services.store?.makeSyncStore())
        try await syncStore.upsertPodcastMap(
            CloudPodcastMap(feedKey: episode.feedKey, cloudPodcastID: "pod-del-tomb")
        )
        try await syncStore.upsertEpisodeMap(
            CloudEpisodeMap(
                feedKey: episode.feedKey,
                episodeKey: episode.episodeKey,
                cloudEpisodeID: "ep-del-tomb",
                cloudPodcastID: "pod-del-tomb"
            )
        )
        #expect(try await syncStore.fetchPodcastMap(feedKey: episode.feedKey)?.cloudPodcastID == "pod-del-tomb")
        await services.addToEnd(episode)
        await services.toggleFavorite(episode)
        #expect(try await services.favoriteRepository?.isFavorite(
            feedKey: episode.feedKey,
            episodeKey: episode.episodeKey
        ) == true)

        _ = try await services.deletePodcast(feedKey: episode.feedKey)

        let subs = try await syncStore.pendingTombstones(kind: .subscription, userID: "user-1")
        let queue = try await syncStore.pendingTombstones(kind: .queue, userID: "user-1")
        let favs = try await syncStore.pendingTombstones(kind: .favorite, userID: "user-1")
        #expect(subs.contains("pod-del-tomb"))
        #expect(queue.contains("ep-del-tomb"))
        #expect(favs.contains("ep-del-tomb"))
    }

    @Test func completedQueuedEpisodeRecordsQueueTombstone() async throws {
        let auth = FakeAuthClient()
        let engine = FakePlaybackEngine()
        let (services, _, _) = try makeServices(auth: auth, playbackEngine: engine)
        services.syncScheduler?.stopPeriodic()
        _ = try await auth.signInEmail(email: "a@b.c", password: "x")

        let episode = try await seedSubscribedEpisode(services, host: "play-q.test", guid: "g-play-q")
        let syncStore = try #require(services.store?.makeSyncStore())
        try await syncStore.upsertEpisodeMap(
            CloudEpisodeMap(
                feedKey: episode.feedKey,
                episodeKey: episode.episodeKey,
                cloudEpisodeID: "ep-play-q",
                cloudPodcastID: "pod-play-q"
            )
        )
        await services.addToEnd(episode)

        let enclosure = try #require(episode.enclosureURL.flatMap(URL.init(string:)))
        let identity = EpisodePlaybackIdentity(
            feedKey: episode.feedKey,
            episodeKey: episode.episodeKey,
            title: episode.title,
            enclosureURL: enclosure,
            durationMs: episode.durationMs
        )
        services.playback?.play(identity)
        await services.playback?.waitForPendingCommands()
        #expect(try await services.queueRepository?.listQueue().count == 1)
        #expect(try await syncStore.pendingTombstones(kind: .queue, userID: "user-1").isEmpty)

        engine.emitEnded()
        await services.playback?.waitForPendingCommands()
        #expect(try await services.queueRepository?.listQueue().isEmpty == true)
        #expect(try await syncStore.pendingTombstones(kind: .queue, userID: "user-1") == ["ep-play-q"])
    }

    @Test func reconfigureAuthRestartsPeriodicWhenSessionRestored() async throws {
        let auth = FakeAuthClient()
        let (services, _, _) = try makeServices(auth: auth)
        services.syncScheduler?.stopPeriodic()
        let before = services.syncScheduler

        // reconfigureAuth swaps scheduler and restores Keychain session (empty in unit tests).
        services.reconfigureAuth(config: SupabaseConfig(url: "", anonKey: ""))
        let after = try #require(services.syncScheduler)
        #expect(after !== before)
        // Manual start still works after replace (logged-in restore path covered by Keychain integration).
        after.startPeriodic()
        try await Task.sleep(nanoseconds: 50_000_000)
        #expect(after.syncInvocationCount >= 1)
        after.stopPeriodic()
    }

    @Test func syncNowBeforeBootstrapIsSkipped() async throws {
        let services = ApplicationServices(
            configurationFactory: { PersistenceStoreConfiguration(inMemory: true) },
            authFactory: { FakeAuthClient() }
        )
        let result = await services.syncNow()
        #expect(result.status == .skipped)
        await #expect(throws: SyncAuthError.notConfigured) {
            try await services.signInEmail(email: "a@b.c", password: "x")
        }
    }

    @Test func authFacadeSignsInSyncsAndSignsOut() async throws {
        let auth = FakeAuthClient()
        let (services, _, _) = try makeServices(auth: auth)
        defer { services.syncScheduler?.stopPeriodic() }

        #expect(services.authConfigured)
        #expect(services.exportDiagnostics().contains("ready"))
        await services.persistPlaybackForTermination()

        try await services.signInEmail(email: "a@b.c", password: "x")
        #expect(services.authSession?.email == "a@b.c")
        let result = await services.syncNow()
        #expect(result.status == .success)
        #expect(await services.lastSyncTime() != nil)

        try await services.signUpEmail(email: "b@b.c", password: "y")
        #expect(services.authSession?.email == "b@b.c")
        try await services.signOut()
        #expect(services.authSession == nil)
    }

    @Test func refreshCancelAndResubscribeRoundTrip() async throws {
        let fetcher = ScriptedFeedFetcher()
        let (services, _, _) = try makeServices(fetcher: fetcher)
        services.syncScheduler?.stopPeriodic()
        let episode = try await seedSubscribedEpisode(services, host: "refresh-svc.test", guid: "g-refresh")
        let repo = try #require(services.subscriptionRepository)
        let canonical = try #require(
            try await repo.fetchSubscription(feedKey: episode.feedKey)?.feed?.canonicalURL
        )
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <rss version="2.0"><channel><title>Svc Show</title>
        <item><title>Svc Ep</title><guid>g-refresh</guid>
        <enclosure url="https://cdn.example/g-refresh.mp3" type="audio/mpeg"/></item>
        <item><title>Fresh Ep</title><guid>g-fresh</guid>
        <enclosure url="https://cdn.example/g-fresh.mp3" type="audio/mpeg"/></item>
        </channel></rss>
        """.data(using: .utf8)!
        await fetcher.enqueue(url: canonical, data: xml)
        await fetcher.enqueue(url: canonical, data: xml)
        await fetcher.enqueue(url: canonical, data: xml)

        services.refresh(feedKey: episode.feedKey)
        try await waitUntil(timeout: 2) {
            let titles = (try? await repo.listEpisodes(feedKey: episode.feedKey, limit: 10, offset: 0)) ?? []
            return titles.contains { $0.title == "Fresh Ep" }
        }
        let beforeAll = await fetcher.fetchCount(for: canonical)
        services.refreshAll()
        try await waitUntil(timeout: 2) {
            await fetcher.fetchCount(for: canonical) > beforeAll
        }

        try await services.cancelSubscription(feedKey: episode.feedKey)
        #expect(try await repo.listSubscriptions().isEmpty)
        let cancelled = try await repo.listSubscriptions(includingCancelled: true)
        #expect(cancelled.first?.status == .cancelled)

        try await services.resubscribe(feedKey: episode.feedKey)
        #expect(try await repo.listSubscriptions().count == 1)
    }

    @Test func queueDownloadHistoryAndPlayEpisode() async throws {
        let (services, _, _) = try makeServices(payload: silentWAV())
        services.syncScheduler?.stopPeriodic()
        let repo = try #require(services.subscriptionRepository)
        let feedURL = URL(string: "https://queue-svc.test/feed.xml")!
        let parsed = ParsedFeed(
            title: "Queue Show",
            link: nil,
            summary: "",
            author: nil,
            artworkURL: nil,
            episodes: ["a", "b"].map { key in
                ParsedEpisode(
                    episodeKey: EpisodeKey.resolve(
                        guid: key,
                        link: nil,
                        enclosureURL: "https://cdn.example/\(key).mp3",
                        title: key,
                        pubDate: Date()
                    )!,
                    title: key,
                    guid: key,
                    enclosureURL: "https://cdn.example/\(key).mp3",
                    pubDate: Date(),
                    durationMs: 200
                )
            },
            skippedCount: 0
        )
        let sub = try await repo.confirmSubscribe(feedURL: feedURL, parsed: parsed)
        let episodes = try await repo.listEpisodes(feedKey: sub.feedKey, limit: 5, offset: 0)
        let first = try #require(episodes.first { $0.title == "a" })
        let second = try #require(episodes.first { $0.title == "b" })

        await services.addToEnd(first)
        await services.playNext(second)
        let order = try await services.queueRepository?.listQueue().map(\.title)
        #expect(order == ["b", "a"])

        try await services.historyRepository?.upsertHistory(
            ListeningHistorySnapshot(
                feedKey: first.feedKey,
                episodeKey: first.episodeKey,
                title: first.title,
                enclosureURL: first.enclosureURL,
                lastListenedAt: Date()
            )
        )
        await services.clearListeningHistory()
        #expect(try await services.historyRepository?.listHistory(limit: 10).isEmpty == true)

        let revision = services.downloadRevision
        let batch = await services.downloadEpisodes(episodes)
        #expect(batch.added == 2)
        #expect(services.downloadRevision > revision)
        let downloads = try #require(services.store?.makeDownloadRepository())
        try await waitUntil(timeout: 2) {
            ((try? await downloads.listAssets().filter(\.isValid).count) ?? 0) == 2
        }

        await services.playEpisode(first)
        try await waitUntil(timeout: 6) {
            guard let status = services.playback?.status else { return false }
            if case .playing = status { return true }
            if case .paused = status { return true }
            if case .failed = status { return true }
            return false
        }
        services.playback?.stopAndClear()
        await services.playback?.waitForPendingCommands()

        let missing = EpisodeSnapshot(
            feedKey: first.feedKey,
            episodeKey: EpisodeKey(rawValue: "missing", source: .guid),
            title: "missing"
        )
        await services.playEpisode(missing)
        await services.playback?.waitForPendingCommands()
        #expect(services.playback?.current == nil)
    }
}

private func waitUntil(timeout: TimeInterval, condition: @escaping @MainActor () async -> Bool) async throws {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if await condition() { return }
        try await Task.sleep(nanoseconds: 20_000_000)
    }
    Issue.record("waitUntil timed out")
}
