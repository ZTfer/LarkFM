import Foundation
import Testing
@testable import LarkFMInfrastructure
import LarkFMCore

@Test func moduleNameIsStable() {
    #expect(LarkFMInfrastructureModule.name == "LarkFMInfrastructure")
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
}
