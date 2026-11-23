import Foundation
import Testing
import LarkFMCore
@testable import LarkFMInfrastructure

actor DelayedFeedFetcher: FeedFetching {
    private let data: Data
    private let delayNanoseconds: UInt64

    init(data: Data, delayNanoseconds: UInt64 = 200_000_000) {
        self.data = data
        self.delayNanoseconds = delayNanoseconds
    }

    nonisolated func fetchData(from url: URL) async throws -> (Data, URL) {
        try await Task.sleep(nanoseconds: delayNanoseconds)
        return (data, url)
    }
}

struct FeedFetcherAndRefreshGapTests {
    private func fixtureBasic() throws -> Data {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<12 {
            url.deleteLastPathComponent()
            let marker = url.appendingPathComponent("packages/contracts/feeds/native-v1/SPEC.md")
            if FileManager.default.fileExists(atPath: marker.path) {
                return try Data(contentsOf: url.appendingPathComponent(
                    "packages/contracts/feeds/native-v1/fixtures/feed-basic-rss20/input.xml"
                ))
            }
        }
        throw PersistenceError.notFound
    }

    @Test @MainActor func invalidateDuringRefreshYieldsStaleDiscarded() async throws {
        let store = try PersistenceStore.open(PersistenceStoreConfiguration(inMemory: true))
        let repo = store.makeSubscriptionRepository()
        let data = try fixtureBasic()
        let feedURL = URL(string: "https://example.com/stale.xml")!
        let sub = try await repo.confirmSubscribe(
            feedURL: feedURL,
            parsed: try RSSFeedParser.parse(data: data)
        )

        let fetcher = DelayedFeedFetcher(data: data, delayNanoseconds: 250_000_000)
        let coordinator = FeedRefreshCoordinator(
            fetcher: fetcher,
            repository: repo,
            interval: .off,
            maxConcurrent: 1
        )

        let task = coordinator.refresh(feedKey: sub.feedKey)
        try await Task.sleep(nanoseconds: 40_000_000)
        coordinator.invalidate(feedKey: sub.feedKey)
        let outcome = await task.value
        #expect(outcome.phase == .staleDiscarded)
    }

    @Test @MainActor func refreshDueSubscriptionsHonorsInterval() async throws {
        let store = try PersistenceStore.open(PersistenceStoreConfiguration(inMemory: true))
        let repo = store.makeSubscriptionRepository()
        let data = try fixtureBasic()
        let parsed = try RSSFeedParser.parse(data: data)
        let feedURL = URL(string: "https://example.com/due.xml")!
        let sub = try await repo.confirmSubscribe(feedURL: feedURL, parsed: parsed)
        // confirmSubscribe leaves lastRefreshedAt nil; stamp via applyRefresh.
        let stamped = try await repo.applyRefresh(feedKey: sub.feedKey, parsed: parsed, finalURL: nil)
        let last = try #require(stamped.subscription.lastRefreshedAt)
        let canonical = try #require(stamped.subscription.feed?.canonicalURL)

        let fetcher = ScriptedFeedFetcher()
        await fetcher.enqueue(url: canonical, data: data)
        let coordinator = FeedRefreshCoordinator(
            fetcher: fetcher,
            repository: repo,
            interval: .minutes60,
            maxConcurrent: 1
        )

        await coordinator.refreshDueSubscriptions(now: last.addingTimeInterval(10))
        let earlyCount = await fetcher.fetchCount(for: canonical)
        #expect(earlyCount == 0)

        await coordinator.refreshDueSubscriptions(now: last.addingTimeInterval(4_000))
        let dueCount = await fetcher.fetchCount(for: canonical)
        #expect(dueCount == 1)
    }

    @Test @MainActor func refreshAllRefreshesActiveFeedsAndSetIntervalPersists() async throws {
        let previous = RefreshSettings.load()
        defer { RefreshSettings.save(previous) }

        let store = try PersistenceStore.open(PersistenceStoreConfiguration(inMemory: true))
        let repo = store.makeSubscriptionRepository()
        let data = try fixtureBasic()
        let parsed = try RSSFeedParser.parse(data: data)
        let feedURL = URL(string: "https://example.com/all.xml")!
        let sub = try await repo.confirmSubscribe(feedURL: feedURL, parsed: parsed)
        let canonical = try #require(sub.feed?.canonicalURL)

        let fetcher = ScriptedFeedFetcher()
        await fetcher.enqueue(url: canonical, data: data)
        let coordinator = FeedRefreshCoordinator(
            fetcher: fetcher,
            repository: repo,
            interval: .off,
            maxConcurrent: 1
        )
        coordinator.setInterval(.off)
        #expect(RefreshSettings.load() == .off)

        await coordinator.refreshAll()
        #expect(coordinator.isRefreshingAll == false)
        #expect(coordinator.perFeedPhase[sub.feedKey.rawValue] == .succeeded)
        #expect(await fetcher.fetchCount(for: canonical) == 1)

        coordinator.setInterval(.minutes30)
        #expect(RefreshSettings.load() == .minutes30)
        coordinator.stopTimer()
    }
}
