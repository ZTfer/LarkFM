import Foundation
import Testing
import LarkFMCore
@testable import LarkFMInfrastructure

@Test func episodeStateWriteCloseReopenKeepsPosition() async throws {
    let configuration = try PersistenceStoreConfiguration.temporaryDisk()
    let storeURL = try #require(configuration.storeURL)

    let feedKey = try FeedKey.fromRawURLString("https://example.com/show.xml")
    let episodeKey = EpisodeKey(rawValue: "ep-one", source: .guid)
    let now = Date(timeIntervalSince1970: 1_700_000_000)

    let first = try PersistenceStore.open(configuration)
    let repo = first.makeEpisodeStateRepository()
    try await repo.upsertProgress(
        EpisodeStateSnapshot(
            feedKey: feedKey,
            episodeKey: episodeKey,
            positionMs: 12_000,
            durationMs: 60_000,
            isCompleted: false,
            lastPlayedAt: now,
            title: "Episode One",
            enclosureURL: "https://cdn.example.com/ep1.mp3"
        )
    )

    let reopened = try PersistenceStore.open(
        PersistenceStoreConfiguration(storeURL: storeURL, inMemory: false)
    )
    let again = reopened.makeEpisodeStateRepository()
    let loaded = try await again.fetchState(feedKey: feedKey, episodeKey: episodeKey)
    #expect(loaded?.positionMs == 12_000)
    #expect(loaded?.durationMs == 60_000)
    #expect(loaded?.title == "Episode One")

    let recent = try await again.fetchMostRecentlyPlayed()
    #expect(recent?.episodeKey == episodeKey)
    #expect(recent?.positionMs == 12_000)
}

@Test func episodeStateSwitchDoesNotCrossWrite() async throws {
    let store = try PersistenceStore.open(PersistenceStoreConfiguration(inMemory: true))
    let repo = store.makeEpisodeStateRepository()
    let feedKey = try FeedKey.fromRawURLString("https://example.com/show.xml")
    let epA = EpisodeKey(rawValue: "a", source: .guid)
    let epB = EpisodeKey(rawValue: "b", source: .guid)
    let t1 = Date(timeIntervalSince1970: 1_700_000_100)
    let t2 = Date(timeIntervalSince1970: 1_700_000_200)

    try await repo.upsertProgress(
        EpisodeStateSnapshot(
            feedKey: feedKey,
            episodeKey: epA,
            positionMs: 5_000,
            lastPlayedAt: t1,
            title: "A",
            enclosureURL: "https://cdn.example.com/a.mp3"
        )
    )
    try await repo.upsertProgress(
        EpisodeStateSnapshot(
            feedKey: feedKey,
            episodeKey: epB,
            positionMs: 9_000,
            lastPlayedAt: t2,
            title: "B",
            enclosureURL: "https://cdn.example.com/b.mp3"
        )
    )

    let a = try await repo.fetchState(feedKey: feedKey, episodeKey: epA)
    let b = try await repo.fetchState(feedKey: feedKey, episodeKey: epB)
    #expect(a?.positionMs == 5_000)
    #expect(b?.positionMs == 9_000)

    let recent = try await repo.fetchMostRecentlyPlayed()
    #expect(recent?.episodeKey == epB)
    #expect(recent?.positionMs == 9_000)
}
