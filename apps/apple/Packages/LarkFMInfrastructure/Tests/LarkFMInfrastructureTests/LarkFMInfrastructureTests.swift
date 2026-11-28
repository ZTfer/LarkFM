import Foundation
import Testing
@testable import LarkFMInfrastructure
import LarkFMCore

@Test func moduleNameIsStable() {
    #expect(LarkFMInfrastructureModule.name == "LarkFMInfrastructure")
}

private func repositoryRoot(filePath: String = #filePath) throws -> URL {
    var url = URL(fileURLWithPath: filePath)
    for _ in 0..<12 {
        url.deleteLastPathComponent()
        let marker = url.appendingPathComponent("packages/contracts/feeds/native-v1/SPEC.md")
        if FileManager.default.fileExists(atPath: marker.path) {
            return url
        }
    }
    throw PersistenceError.notFound
}

@Test func writeCloseReopenKeepsSingleSubscription() async throws {
    let configuration = try PersistenceStoreConfiguration.temporaryDisk()
    let storeURL = try #require(configuration.storeURL)

    let first = try PersistenceStore.open(configuration)
    let repository = first.makeSubscriptionRepository()
    let url = URL(string: "https://example.com/podcast.xml")!

    let firstWrite = try await repository.upsertFeedAndSubscribe(
        url: url,
        title: "Example Podcast",
        author: "Host"
    )
    let secondWrite = try await repository.upsertFeedAndSubscribe(
        url: url,
        title: "Example Podcast Updated",
        author: "Host"
    )

    #expect(firstWrite.feedKey == secondWrite.feedKey)
    let listed = try await repository.listSubscriptions()
    #expect(listed.count == 1)
    #expect(listed[0].feed?.title == "Example Podcast Updated")

    // Drop the first container and reopen from the same path.
    let reopened = try PersistenceStore.open(
        PersistenceStoreConfiguration(storeURL: storeURL, inMemory: false)
    )
    let reopenedRepository = reopened.makeSubscriptionRepository()
    let afterReopen = try await reopenedRepository.listSubscriptions()
    #expect(afterReopen.count == 1)
    #expect(afterReopen[0].feedKey == firstWrite.feedKey)
    #expect(afterReopen[0].feed?.title == "Example Podcast Updated")
}

@Test func injectedOpenFailureDoesNotCreateStoreFile() throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("LarkFM-fail-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let storeURL = directory.appendingPathComponent("library.store")

    let configuration = PersistenceStoreConfiguration(
        storeURL: storeURL,
        inMemory: false,
        forceOpenFailure: true
    )

    #expect(throws: StoreBootstrapError.injectedFailure) {
        try PersistenceStore.open(configuration)
    }
    #expect(FileManager.default.fileExists(atPath: storeURL.path) == false)
}

@Test func confirmSubscribePersistsEpisodesAndDedups() async throws {
    let configuration = try PersistenceStoreConfiguration.temporaryDisk()
    let storeURL = try #require(configuration.storeURL)
    let fixture = try repositoryRoot()
        .appendingPathComponent("packages/contracts/feeds/native-v1/fixtures/feed-basic-rss20/input.xml")
    let data = try Data(contentsOf: fixture)
    let parsed = try RSSFeedParser.parse(data: data)
    let feedURL = URL(string: "https://example.com/basic.xml")!

    let first = try PersistenceStore.open(configuration)
    let repository = first.makeSubscriptionRepository()
    _ = try await repository.confirmSubscribe(feedURL: feedURL, parsed: parsed)
    _ = try await repository.confirmSubscribe(feedURL: feedURL, parsed: parsed)

    let subscriptions = try await repository.listSubscriptions()
    #expect(subscriptions.count == 1)
    let feedKey = try #require(subscriptions.first?.feedKey)
    let episodes = try await repository.listEpisodes(feedKey: feedKey, limit: 50, offset: 0)
    #expect(episodes.count == 2)

    let reopened = try PersistenceStore.open(
        PersistenceStoreConfiguration(storeURL: storeURL, inMemory: false)
    )
    let again = reopened.makeSubscriptionRepository()
    let after = try await again.listSubscriptions()
    #expect(after.count == 1)
    let episodesAgain = try await again.listEpisodes(feedKey: feedKey, limit: 50, offset: 0)
    #expect(episodesAgain.count == 2)
}

@Test @MainActor func applicationServicesRetryAfterInjectedFailure() {
    final class FailureFlag: @unchecked Sendable {
        var value: Bool
        init(_ value: Bool) { self.value = value }
    }

    let shouldFail = FailureFlag(true)
    let services = ApplicationServices {
        PersistenceStoreConfiguration(
            inMemory: true,
            forceOpenFailure: shouldFail.value
        )
    }

    services.bootstrap()
    guard case .unavailable = services.phase else {
        Issue.record("Expected unavailable phase after injected failure")
        return
    }

    shouldFail.value = false
    services.retryOpenStore()
    guard case .ready = services.phase else {
        Issue.record("Expected ready phase after retry")
        return
    }
    #expect(services.subscriptionRepository != nil)
    #expect(services.playback != nil)
}

@Test func applicationLibraryUsesLarkFMStorePath() throws {
    let configuration = try PersistenceStoreConfiguration.applicationLibrary()
    let storeURL = try #require(configuration.storeURL)
    #expect(storeURL.lastPathComponent == "library.store")
    #expect(storeURL.pathComponents.suffix(2) == ["LarkFM", "library.store"])
    #expect(configuration.inMemory == false)
}

@Test func quarantineStoreFilesAllowsFreshOpen() throws {
    let configuration = try PersistenceStoreConfiguration.temporaryDisk()
    let storeURL = try #require(configuration.storeURL)

    _ = try PersistenceStore.open(configuration)
    #expect(FileManager.default.fileExists(atPath: storeURL.path))

    let refreshMetadataURL = FeedRefreshMetadataStore.fileURL(forStore: storeURL)
    try Data("{}".utf8).write(to: refreshMetadataURL)
    try PersistenceStore.quarantineStoreFiles(at: storeURL)
    #expect(FileManager.default.fileExists(atPath: storeURL.path) == false)
    #expect(FileManager.default.fileExists(atPath: refreshMetadataURL.path) == false)

    let reopened = try PersistenceStore.open(
        PersistenceStoreConfiguration(storeURL: storeURL, inMemory: false)
    )
    #expect(reopened.configuration.storeURL == storeURL)
}

@Test @MainActor func applicationServicesResetLibraryQuarantinesAndReopens() async throws {
    let configuration = try PersistenceStoreConfiguration.temporaryDisk()
    let storeURL = try #require(configuration.storeURL)
    let services = ApplicationServices {
        PersistenceStoreConfiguration(storeURL: storeURL, inMemory: false)
    }

    services.bootstrap()
    guard case .ready = services.phase else {
        Issue.record("Expected ready phase before reset")
        return
    }
    #expect(FileManager.default.fileExists(atPath: storeURL.path))

    let repository = try #require(services.subscriptionRepository)
    _ = try await repository.upsertFeedAndSubscribe(
        url: URL(string: "https://example.com/reset-library.xml")!,
        title: "Before Reset",
        author: nil
    )
    let before = try await repository.listSubscriptions()
    #expect(before.count == 1)

    services.resetLibraryAndReopen()
    guard case .ready = services.phase else {
        Issue.record("Expected ready phase after reset")
        return
    }
    let after = try await services.subscriptionRepository?.listSubscriptions() ?? []
    #expect(after.isEmpty)
}
