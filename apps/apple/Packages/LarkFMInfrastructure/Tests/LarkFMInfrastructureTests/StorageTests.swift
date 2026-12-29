import Foundation
import LarkFMCore
@testable import LarkFMInfrastructure
import Testing

@Test @MainActor func storageCountsManagedFilesAndCleansOnlySelectedDownloads() async throws {
    let store = try PersistenceStore.open(PersistenceStoreConfiguration(inMemory: true))
    let repository = store.makeDownloadRepository()
    let files = try DownloadFileStore.temporaryRoot()
    defer { try? FileManager.default.removeItem(at: files.rootURL) }
    let artwork = try ArtworkDiskCache(rootURL: files.rootURL.appendingPathComponent("artwork"))
    try artwork.store(Data(count: 13), for: URL(string: "https://example.org/image")!)
    let library = files.rootURL.appendingPathComponent("library.store")
    for suffix in ["", "-wal", "-shm", ".feed-refresh.json", ".quarantine-old"] {
        try Data(count: 4).write(to: URL(fileURLWithPath: library.path + suffix))
    }
    try Data(count: 7).write(to: files.rootURL.appendingPathComponent("job.audio.partial"))

    let first = FeedKey(rawValue: "first")
    let second = FeedKey(rawValue: "second")
    let playing = EpisodeKey(rawValue: "playing", source: .guid)
    for (feed, name, bytes) in [(first, "playing", 20), (first, "same", 30), (second, "same", 40),
                                (first, "missing", 0), (second, "invalid", 0)] {
        let key = EpisodeKey(rawValue: name, source: .guid)
        let path = files.finalRelativePath(feedKey: feed, episodeKey: key)
        if name != "missing" { try Data(count: bytes).write(to: files.absoluteURL(relativePath: path)) }
        try await repository.upsertAsset(DownloadAssetSnapshot(
            feedKey: feed, episodeKey: key, title: name, enclosureURL: "https://example.org/audio",
            relativePath: path, byteSize: nil, isValid: name != "invalid"
        ))
    }
    let coordinator = DownloadCoordinator(
        store: repository, files: files, transport: ScriptedDownloadTransport(script: .succeed(Data()))
    )
    await coordinator.reloadSnapshots()
    let cleanup = CleanupService(
        downloads: coordinator, store: repository, files: files, episodeState: { nil },
        currentPlayback: {
            EpisodePlaybackIdentity(feedKey: first, episodeKey: playing, title: "Playing",
                                    enclosureURL: URL(string: "https://example.org/audio")!)
        },
        subscriptionEpisodes: { _ in [] }, storeURL: library, artwork: ArtworkImageLoader(diskCache: artwork)
    )

    let snapshot = await cleanup.storageSnapshot()
    #expect(snapshot.audio == 97)
    #expect(snapshot.artwork == 13)
    #expect(snapshot.other == 16)
    #expect(snapshot.total == 126)
    #expect(snapshot.episodes.map(\.bytes) == [40, 30, 20])
    #expect(snapshot.podcasts.map(\.bytes) == [50, 40])
    let group = try #require(snapshot.podcasts.first)
    #expect(group.id == first)
    let scope = CleanupScope.selection(Set(group.episodes.map(\.id)))
    let estimate = await cleanup.estimate(scope)
    #expect(estimate == CleanupEstimate(candidateCount: 1, estimatedBytes: 30, protectedCount: 1))
    #expect(await cleanup.estimate(.podcast(first)) == estimate)
    let secondSelection = CleanupScope.selection(["second|same", "second|invalid"])
    let secondEstimate = await cleanup.estimate(secondSelection)
    #expect(secondEstimate == CleanupEstimate(candidateCount: 1, estimatedBytes: 40, protectedCount: 0))
    #expect(await cleanup.estimate(.podcast(second)) == secondEstimate)
    let report = await cleanup.perform(scope)
    #expect(report == CleanupReport(removedFiles: 1, skippedProtected: 1, freedBytes: 30))
    let remaining = await cleanup.storageSnapshot()
    #expect(remaining.episodes.map(\.id) == ["second|same", "first|playing"])
    #expect(remaining.total == 96)

    let paused = try #require(remaining.episodes.first?.asset)
    try await repository.upsertJob(DownloadJobSnapshot(
        feedKey: paused.feedKey, episodeKey: paused.episodeKey, title: paused.title,
        enclosureURL: paused.enclosureURL, status: .paused
    ))
    await coordinator.reloadSnapshots()
    let protected = await cleanup.perform(.selection([paused.id]))
    #expect(protected == CleanupReport(removedFiles: 0, skippedProtected: 1, freedBytes: 0))

    #expect(await cleanup.estimate(.artwork) == CleanupEstimate(candidateCount: 1, estimatedBytes: 13, protectedCount: 0))
    let images = await cleanup.perform(.artwork)
    #expect(images == CleanupReport(removedFiles: 1, skippedProtected: 0, freedBytes: 13))
    #expect(await cleanup.artworkBytes() == 0)
    let afterImages = await cleanup.storageSnapshot()
    #expect(afterImages.artwork == 0)
    #expect(afterImages.audio == remaining.audio)
    #expect(afterImages.other == remaining.other)
    #expect(afterImages.episodes.map(\.id) == remaining.episodes.map(\.id))
    #expect(await cleanup.perform(.podcast(second)) == protected)
    #expect(try await repository.listAssets().contains { $0.id == "second|invalid" })
}

@Test func emptyStorageHasZeroUsage() throws {
    let files = try DownloadFileStore.temporaryRoot()
    defer { try? FileManager.default.removeItem(at: files.rootURL) }
    let snapshot = StorageSnapshot(assets: [], files: files, artworkBytes: 0, storeURL: nil)
    #expect(snapshot.total == 0)
    #expect(snapshot.episodes.isEmpty)
    #expect(snapshot.podcasts.isEmpty)
}
