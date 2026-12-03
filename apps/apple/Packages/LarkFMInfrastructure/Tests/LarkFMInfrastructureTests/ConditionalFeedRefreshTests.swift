import Foundation
import LarkFMCore
import Testing
@testable import LarkFMInfrastructure

@MainActor
struct ConditionalFeedRefreshTests {
    private let url = URL(string: "https://example.test/feed.xml")!

    @Test func legacyValidatorsAreReplacedAfterBackfillingEpisodeArtwork() async throws {
        let repository = try memoryRepository()
        let subscription = try await seed(repository, url: url)
        let artwork = "https://example.test/episode.png"
        let previousValidators = FeedHTTPValidators(etag: "unchanged")
        let metadataURL = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: metadataURL) }
        let legacyBody = FeedRefreshMetadata.Body(
            finalURL: url, validators: previousValidators,
            contentUpdatedAt: try #require(subscription.feed).updatedAt, parserVersion: nil
        )
        let metadata = try #require(FeedRefreshMetadata(subscription: subscription, body: legacyBody))
        FeedRefreshMetadataStore(fileURL: metadataURL).set(metadata, for: subscription.feedKey)
        let fetcher = ConditionalFeedStub()
        let coordinator = FeedRefreshCoordinator(fetcher: fetcher, repository: repository, metadataFileURL: metadataURL)

        await fetcher.enqueue(.notModified(finalURL: url, validators: previousValidators, wasConditional: false), for: url)
        await fetcher.enqueue(.body(Data("""
            <rss version="2.0" xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd">
            <channel><title>Test feed</title>
            <item><guid>one</guid><title>one</title><itunes:image href="\(artwork)"/></item>
            </channel></rss>
            """.utf8), finalURL: url, validators: previousValidators), for: url)
        let first = await coordinator.refresh(feedKey: subscription.feedKey).value
        #expect(first.phase == .succeeded)
        #expect(first.newEpisodes == 0)
        #expect(try await repository.listEpisodes(feedKey: subscription.feedKey, limit: 10, offset: 0).first?.artworkURL == artwork)

        let reopened = FeedRefreshCoordinator(fetcher: fetcher, repository: repository, metadataFileURL: metadataURL)
        await fetcher.enqueue(.notModified(finalURL: url, validators: previousValidators, wasConditional: true), for: url)
        #expect(await reopened.refresh(feedKey: subscription.feedKey).value.phase == .succeeded)
        #expect(await fetcher.requests(for: url).map(\.validators) == [nil, nil, previousValidators])
    }

    @Test func successfulBodyAndNotModifiedSurviveReopenWithoutTouchingContent() async throws {
        let configuration = try PersistenceStoreConfiguration.temporaryDisk()
        let storeURL = try #require(configuration.storeURL)
        defer { try? FileManager.default.removeItem(at: storeURL.deletingLastPathComponent()) }
        let metadataURL = FeedRefreshMetadataStore.fileURL(forStore: storeURL)
        let repository = try PersistenceStore.open(configuration).makeSubscriptionRepository()
        let subscribed = try await seed(repository, url: url)
        let fetcher = ConditionalFeedStub()
        var downloadCandidates: [[EpisodeSnapshot]] = []
        func makeCoordinator(_ repository: SubscriptionStore) -> FeedRefreshCoordinator {
            FeedRefreshCoordinator(
                fetcher: fetcher, repository: repository, metadataFileURL: metadataURL, interval: .minutes60,
                onRefreshSucceeded: { downloadCandidates.append($1) }
            )
        }
        let original = FeedHTTPValidators(etag: "v1", lastModified: "Tue, 25 Nov 2025 09:10:00 GMT")
        await fetcher.enqueue(.body(feed("one", "two"), finalURL: url, validators: original), for: url)
        let coordinator = makeCoordinator(repository)
        let first = await coordinator.refresh(feedKey: subscribed.feedKey).value
        #expect(first.phase == .succeeded)
        #expect(first.newEpisodes == 1)
        #expect(downloadCandidates.map(\.count) == [1])
        let saved = try #require(await repository.fetchSubscription(feedKey: subscribed.feedKey))
        let savedEpisodes = try await repository.listEpisodes(feedKey: subscribed.feedKey, limit: 10, offset: 0)
        try await repository.markRefreshFailure(matching: saved, message: "A previous error")

        let reopened = try PersistenceStore.open(configuration).makeSubscriptionRepository()
        let resumed = makeCoordinator(reopened)
        await fetcher.enqueue(.notModified(finalURL: url, validators: .init(etag: "unexpected"), wasConditional: true),
                              for: url)
        await resumed.refreshAll()
        #expect(resumed.lastManualOutcomes?.map(\.phase) == [.succeeded])
        #expect(resumed.lastManualOutcomes?.map(\.newEpisodes) == [0])
        #expect(downloadCandidates.map(\.count) == [1])
        let checked = try #require(await reopened.fetchSubscription(feedKey: subscribed.feedKey))
        #expect(checked.feed?.updatedAt == saved.feed?.updatedAt)
        #expect(try #require(checked.lastRefreshedAt) > #require(saved.lastRefreshedAt))
        #expect(checked.lastRefreshError == nil)
        #expect(try await reopened.listEpisodes(feedKey: subscribed.feedKey, limit: 10, offset: 0) == savedEpisodes)

        await fetcher.enqueue(.body(feed("one", "two", "three"), finalURL: url, validators: .init(etag: "v2")),
                              for: url)
        let third = await resumed.refresh(feedKey: subscribed.feedKey).value
        #expect(third.newEpisodes == 1)
        #expect(downloadCandidates.map(\.count) == [1, 1])
        #expect(await fetcher.requests(for: url).map(\.validators) == [nil, original, original])
    }

    @Test func guidUpgradeWaitsForDownloadAndRetriesWithTheFeedBody() async throws {
        let store = try PersistenceStore.open(PersistenceStoreConfiguration(inMemory: true))
        let repository = store.makeSubscriptionRepository()
        let downloadStore = store.makeDownloadRepository()
        let transport = SwitchableDownloadTransport(mode: .hangCarryingResume(Data([1, 2, 3])))
        let files = try DownloadFileStore.temporaryRoot()
        defer { try? FileManager.default.removeItem(at: files.rootURL) }
        let downloads = DownloadCoordinator(store: downloadStore, files: files, transport: transport)
        func feedWithGUID(_ guid: String?) -> Data {
            let tag = guid.map { "<guid>\($0)</guid>" } ?? ""
            return Data("""
                <rss version="2.0"><channel><title>Test feed</title><item><title>One</title>
                <link>https://example.test/one</link>
                <enclosure url="https://example.test/one.mp3" type="audio/mpeg" length="3"/>
                \(tag)</item></channel></rss>
                """.utf8)
        }
        let subscription = try await repository.confirmSubscribe(
            feedURL: url, parsed: RSSFeedParser.parse(data: feedWithGUID(nil))
        )
        let key = subscription.feedKey
        let before = try #require(await repository.listEpisodes(feedKey: key, limit: 1, offset: 0).first)
        #expect(await downloads.enqueue(
            feedKey: key, episodeKey: before.episodeKey, title: before.title,
            enclosureURL: try #require(before.enclosureURL)
        ))
        await transport.waitUntilStarted()

        let fetcher = ConditionalFeedStub()
        let refresh = FeedRefreshCoordinator(fetcher: fetcher, repository: repository, interval: .off)
        let updated = FeedFetchResponse.body(feedWithGUID("publisher-guid"), finalURL: url, validators: .init(etag: "v2"))
        await fetcher.enqueue(updated, for: url)
        #expect(await refresh.refresh(feedKey: key).value.phase == .succeeded)
        #expect(try await repository.listEpisodes(feedKey: key, limit: 5, offset: 0).map(\.episodeKey) == [before.episodeKey])

        await downloads.pause(feedKey: key, episodeKey: before.episodeKey)
        try await waitUntilThrowing(timeout: 2) {
            (try? await downloadStore.fetchJob(feedKey: key, episodeKey: before.episodeKey)?.status) == .paused
        }
        #expect(try await downloadStore.listJobs().map(\.status) == [.paused])
        #expect(try await downloadStore.fetchResumeData(feedKey: key, episodeKey: before.episodeKey) == Data([1, 2, 3]))

        transport.setMode(.script(.resumeThenSucceed(Data([4, 5, 6]))))
        await downloads.resume(feedKey: key, episodeKey: before.episodeKey)
        try await waitUntilThrowing(timeout: 2) {
            (try? await downloadStore.listJobs().isEmpty) == true
        }
        let oldPath = try #require(await downloadStore.fetchAsset(feedKey: key, episodeKey: before.episodeKey)?.relativePath)
        await fetcher.enqueue(updated, for: url)
        #expect(await refresh.refresh(feedKey: key).value.phase == .succeeded)
        #expect(await fetcher.requests(for: url).map(\.validators) == [nil, nil])
        let episodes = try await repository.listEpisodes(feedKey: key, limit: 5, offset: 0)
        #expect(episodes.count == 1)
        let after = try #require(episodes.first)
        #expect(after.episodeKey.source == .guid)
        #expect(try await downloadStore.fetchAsset(feedKey: key, episodeKey: after.episodeKey)?.relativePath == oldPath)
        #expect(files.fileExists(relativePath: oldPath))
    }

    @Test func mismatchedSourceAndUnsolicitedNotModifiedRecoverWithoutValidators() async throws {
        let repository = try memoryRepository()
        let subscribed = try await seed(repository, url: url)
        let fetcher = ConditionalFeedStub()
        let coordinator = FeedRefreshCoordinator(fetcher: fetcher, repository: repository, interval: .off)
        await fetcher.enqueue(.body(feed("one"), finalURL: url, validators: .init(etag: "old")), for: url)
        _ = await coordinator.refresh(feedKey: subscribed.feedKey).value

        let moved = URL(string: "https://other.example.test/moved.xml")!
        _ = try await repository.applyRefresh(
            feedKey: subscribed.feedKey, parsed: RSSFeedParser.parse(data: feed("one")), finalURL: moved
        )
        await fetcher.enqueue(.notModified(finalURL: moved, validators: .init(), wasConditional: false), for: moved)
        await fetcher.enqueue(.body(feed("one", "two"), finalURL: moved, validators: .init()), for: moved)
        let recovered = await coordinator.refresh(feedKey: subscribed.feedKey).value
        #expect(recovered.phase == .succeeded)
        #expect(recovered.newEpisodes == 1)

        await fetcher.enqueue(.body(feed("one", "two"), finalURL: moved, validators: .init()), for: moved)
        _ = await coordinator.refresh(feedKey: subscribed.feedKey).value
        #expect(await fetcher.requests(for: moved).map(\.validators) == [nil, nil, nil])
    }

    @Test func parseAndSaveFailuresDoNotPublishNewValidators() async throws {
        let store = try memoryRepository()
        let subscribed = try await seed(store, url: url)
        let repository = SaveFailingRefreshRepository(store: store)
        let fetcher = ConditionalFeedStub()
        let coordinator = FeedRefreshCoordinator(fetcher: fetcher, repository: repository, interval: .off)
        await fetcher.enqueue(.body(Data("<html>invalid</html>".utf8), finalURL: url, validators: .init(etag: "bad")),
                              for: url)
        await fetcher.enqueue(.body(feed("one", "two"), finalURL: url, validators: .init(etag: "unsaved")), for: url)
        await fetcher.enqueue(.body(feed("one", "two"), finalURL: url, validators: .init(etag: "saved")), for: url)

        for _ in 0..<2 {
            let outcome = await coordinator.refresh(feedKey: subscribed.feedKey).value
            guard case .failed = outcome.phase else { Issue.record("Expected refresh failure"); return }
            #expect(try await store.fetchSubscription(feedKey: subscribed.feedKey)?.lastRefreshedAt == nil)
        }

        await repository.allowSaves()
        #expect(await coordinator.refresh(feedKey: subscribed.feedKey).value.newEpisodes == 1)
        #expect(await fetcher.requests(for: url).map(\.validators) == [nil, nil, nil])
    }

    @Test func scheduledBackoffSurvivesRestartAndManualRefreshCanClearIt() async throws {
        let repository = try memoryRepository()
        let failed = try await seed(repository, url: url)
        let healthyURL = URL(string: "https://example.test/healthy.xml")!
        let healthy = try await seed(repository, url: healthyURL)
        let fetcher = ConditionalFeedStub()
        let metadata = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: metadata) }
        func makeCoordinator() -> FeedRefreshCoordinator {
            FeedRefreshCoordinator(fetcher: fetcher, repository: repository, metadataFileURL: metadata, interval: .minutes60)
        }
        await fetcher.fail(.httpStatus(503), for: url)
        await fetcher.enqueue(.body(feed("one"), finalURL: healthyURL, validators: .init(etag: "healthy")), for: healthyURL)
        let reference = Date()
        await makeCoordinator().refreshDueSubscriptions(now: reference)

        let resumed = makeCoordinator()
        await resumed.refreshDueSubscriptions(now: reference.addingTimeInterval(20))
        #expect(await fetcher.requests(for: url).count == 1)
        #expect(await fetcher.requests(for: healthyURL).count == 1)
        #expect(try await repository.fetchSubscription(feedKey: healthy.feedKey)?.lastRefreshedAt != nil)

        await fetcher.fail(.httpStatus(503), for: url)
        await fetcher.enqueue(.notModified(finalURL: healthyURL, validators: .init(), wasConditional: true), for: healthyURL)
        let second = reference.addingTimeInterval(3_630)
        await resumed.refreshDueSubscriptions(now: second)
        #expect(await fetcher.requests(for: url).map(\.mode) == [.scheduled, .scheduled])
        #expect(await fetcher.requests(for: healthyURL).map(\.validators?.etag) == [nil, "healthy"])
        let snapshot = try #require(await repository.fetchSubscription(feedKey: failed.feedKey))
        let pending = try #require(FeedRefreshMetadataStore(fileURL: metadata).record(for: snapshot))
        #expect(pending.nextAttempt(interval: 3_600) == second.addingTimeInterval(7_200))

        await fetcher.enqueue(.body(feed("one"), finalURL: url, validators: .init()), for: url)
        #expect(await resumed.refresh(feedKey: failed.feedKey).value.phase == .succeeded)
        #expect(await fetcher.requests(for: url).map(\.mode) == [.scheduled, .scheduled, .foreground])
        let checked = try #require(await repository.fetchSubscription(feedKey: failed.feedKey))
        #expect(FeedRefreshMetadataStore(fileURL: metadata).record(for: checked)?.nextAttempt(interval: 3_600) == nil)
    }

    @Test func retryAfterAppliesAcrossRestartAndSuccessfulRefreshClearsIt() async throws {
        let repository = try memoryRepository()
        let subscription = try await seed(repository, url: url)
        let fetcher = ConditionalFeedStub()
        let metadata = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: metadata) }
        func makeCoordinator() -> FeedRefreshCoordinator {
            FeedRefreshCoordinator(fetcher: fetcher, repository: repository, metadataFileURL: metadata, interval: .minutes60)
        }

        let deadline = Date().addingTimeInterval(7_200)
        await fetcher.fail(.retryAfter(status: 429, date: deadline), for: url)
        #expect(await makeCoordinator().refresh(feedKey: subscription.feedKey).value.phase == .deferred(until: deadline))

        let reopened = makeCoordinator()
        await reopened.refreshDueSubscriptions(now: deadline.addingTimeInterval(-30))
        #expect(await reopened.refresh(feedKey: subscription.feedKey).value.phase == .deferred(until: deadline))
        #expect(await fetcher.requests(for: url).count == 1)

        await fetcher.enqueue(.body(feed("one"), finalURL: url, validators: .init()), for: url)
        await reopened.refreshDueSubscriptions(now: deadline.addingTimeInterval(1))
        #expect(reopened.perFeedPhase[subscription.feedKey.rawValue] == .succeeded)
        #expect(await fetcher.requests(for: url).count == 2)
        #expect(try await repository.fetchSubscription(feedKey: subscription.feedKey)?.lastRefreshError == nil)
    }

    @Test func backoffCapsAtSixHoursOrTheConfiguredInterval() throws {
        let key = FeedKey.fromNormalizedURL(url)
        let subscription = SubscriptionSnapshot(
            feedKey: key, status: .active, feed: FeedSnapshot(feedKey: key, canonicalURL: url, title: "A")
        )
        var metadata = try #require(FeedRefreshMetadata(subscription: subscription))
        let failedAt = Date()
        for hours in [1, 2, 4, 6, 6] {
            metadata.recordScheduledFailure(at: failedAt)
            #expect(metadata.nextAttempt(interval: 3_600) == failedAt.addingTimeInterval(Double(hours * 3_600)))
        }
        #expect(metadata.nextAttempt(interval: 43_200) == failedAt.addingTimeInterval(43_200))
    }

    private func memoryRepository() throws -> SubscriptionStore {
        try PersistenceStore.open(PersistenceStoreConfiguration(inMemory: true)).makeSubscriptionRepository()
    }

    private func seed(_ repository: SubscriptionStore, url: URL) async throws -> SubscriptionSnapshot {
        try await repository.confirmSubscribe(feedURL: url, parsed: RSSFeedParser.parse(data: feed("one")))
    }

    private func feed(_ ids: String...) -> Data {
        let items = ids.map { "<item><guid>\($0)</guid><title>\($0)</title></item>" }.joined()
        return Data("<rss version=\"2.0\"><channel><title>Test feed</title>\(items)</channel></rss>".utf8)
    }
}

private actor ConditionalFeedStub: FeedFetching {
    struct Request: Sendable {
        let validators: FeedHTTPValidators?
        let mode: FeedFetchMode
    }

    private var replies: [URL: [Result<FeedFetchResponse, FeedFetchError>]] = [:]
    private var requestsByURL: [URL: [Request]] = [:]

    func enqueue(_ response: FeedFetchResponse, for url: URL) { replies[url, default: []].append(.success(response)) }
    func fail(_ error: FeedFetchError, for url: URL) { replies[url, default: []].append(.failure(error)) }
    func requests(for url: URL) -> [Request] { requestsByURL[url, default: []] }

    func fetchData(from url: URL) async throws -> (Data, URL) {
        guard case .body(let data, let finalURL, _) = try await fetchRefresh(from: url, conditional: nil, mode: .foreground)
        else { throw FeedFetchError.invalidResponse }
        return (data, finalURL)
    }

    func fetchRefresh(from url: URL, conditional: FeedConditionalRequest?, mode: FeedFetchMode) async throws -> FeedFetchResponse {
        requestsByURL[url, default: []].append(Request(validators: conditional?.validators, mode: mode))
        guard replies[url]?.isEmpty == false else { throw FeedFetchError.invalidResponse }
        return try replies[url, default: []].removeFirst().get()
    }
}

private actor SaveFailingRefreshRepository: FeedRefreshRepository {
    let store: SubscriptionStore
    private var allowsSave = false

    init(store: SubscriptionStore) { self.store = store }
    func allowSaves() { allowsSave = true }

    func fetchSubscription(feedKey: FeedKey) async throws -> SubscriptionSnapshot? {
        try await store.fetchSubscription(feedKey: feedKey)
    }

    func listSubscriptions(includingCancelled: Bool) async throws -> [SubscriptionSnapshot] {
        try await store.listSubscriptions(includingCancelled: includingCancelled)
    }

    func applyRefresh(
        feedKey: FeedKey, parsed: ParsedFeed, finalURL: URL?, matching expected: SubscriptionSnapshot?
    ) async throws -> RefreshApplyResult {
        guard allowsSave else { throw PersistenceError.saveFailed("Injected transaction failure") }
        return try await store.applyRefresh(feedKey: feedKey, parsed: parsed, finalURL: finalURL, matching: expected)
    }

    func markRefreshNotModified(matching expected: SubscriptionSnapshot) async throws -> SubscriptionSnapshot {
        try await store.markRefreshNotModified(matching: expected)
    }

    func markRefreshFailure(matching expected: SubscriptionSnapshot, message: String) async throws {
        try await store.markRefreshFailure(matching: expected, message: message)
    }
}
