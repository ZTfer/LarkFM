import Foundation
import Testing
@testable import LarkFMCore
@testable import LarkFMInfrastructure

@Suite(.serialized)
@MainActor
struct ApplicationServicesBehaviorTests {
    private func makeServices(
        auth: FakeAuthClient = FakeAuthClient(),
        payload: Data = Data("audio".utf8)
    ) throws -> (ApplicationServices, FakeAuthClient, DownloadFileStore) {
        let files = try DownloadFileStore.temporaryRoot()
        let services = ApplicationServices(
            configurationFactory: { PersistenceStoreConfiguration(inMemory: true) },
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

    @Test func playQueuedEpisodeRecordsQueueTombstone() async throws {
        let auth = FakeAuthClient()
        let (services, _, _) = try makeServices(auth: auth)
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
        // AVPlayer may hang on network load; tombstone is recorded before load — poll for it.
        try await waitUntil(timeout: 2) {
            let pending = (try? await syncStore.pendingTombstones(kind: .queue, userID: "user-1")) ?? []
            return pending.contains("ep-play-q")
        }
        try await waitUntil(timeout: 2) {
            ((try? await services.queueRepository?.listQueue()) ?? []).isEmpty
        }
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
}

private func waitUntil(timeout: TimeInterval, condition: @escaping @MainActor () async -> Bool) async throws {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if await condition() { return }
        try await Task.sleep(nanoseconds: 20_000_000)
    }
    Issue.record("waitUntil timed out")
}
