import Foundation
import Testing
import LarkFMCore
@testable import LarkFMInfrastructure

actor PartialOPMLFeedFetcher: FeedFetching {
    private let failingHost: String

    init(failingHost: String) {
        self.failingHost = failingHost
    }

    nonisolated func fetchData(from url: URL) async throws -> (Data, URL) {
        if url.host == failingHost {
            throw FeedFetchError.httpStatus(500)
        }
        let xml = """
        <?xml version="1.0"?>
        <rss version="2.0"><channel><title>OPML Stub</title>
        <item><title>Ep</title><guid>\(url.absoluteString)</guid>
        <enclosure url="https://cdn.example.com/ep.mp3" length="1" type="audio/mpeg"/>
        </item></channel></rss>
        """
        return (Data(xml.utf8), url)
    }
}

struct OPMLPartialImportTests {
    @Test @MainActor func importSelectedReportsPartialFailuresAndSkipsExisting() async throws {
        let store = try PersistenceStore.open(PersistenceStoreConfiguration(inMemory: true))
        let repository = store.makeSubscriptionRepository()

        let existingURL = try FeedURLNormalizer.normalize("https://ok.example.com/existing.xml")
        _ = try await repository.confirmSubscribe(
            feedURL: existingURL,
            parsed: ParsedFeed(
                title: "Existing",
                link: nil,
                summary: "",
                author: nil,
                artworkURL: nil,
                episodes: [],
                skippedCount: 0
            )
        )

        let fetcher = PartialOPMLFeedFetcher(failingHost: "bad.example.com")
        let service = OPMLImportService(repository: repository, fetcher: fetcher)
        let report = await service.importSelected([
            OPMLImportPlanItem(title: "Existing", xmlURL: existingURL.absoluteString, alreadySubscribed: true),
            OPMLImportPlanItem(title: "Good", xmlURL: "https://ok.example.com/good.xml", alreadySubscribed: false),
            OPMLImportPlanItem(title: "Bad", xmlURL: "https://bad.example.com/bad.xml", alreadySubscribed: false),
        ])

        #expect(report.skippedExisting == 1)
        #expect(report.subscribed == 1)
        #expect(report.failed == 1)
        #expect(report.failures.count == 1)
    }

    @Test @MainActor func buildPlanThrowsWhenNoValidFeeds() async throws {
        let store = try PersistenceStore.open(PersistenceStoreConfiguration(inMemory: true))
        let repository = store.makeSubscriptionRepository()
        let service = OPMLImportService(repository: repository, fetcher: StubAlwaysOKFetcher())
        let empty = Data("""
        <?xml version="1.0"?><opml version="2.0"><head><title>x</title></head><body>
        <outline type="rss" text="Bad" xmlURL="not-a-url" />
        </body></opml>
        """.utf8)
        // Invalid xmlURL skipped by normalizer; no items → noFeeds
        await #expect(throws: OPMLError.noFeeds) {
            _ = try await service.buildPlan(from: empty)
        }
    }
}

private struct StubAlwaysOKFetcher: FeedFetching {
    func fetchData(from url: URL) async throws -> (Data, URL) {
        (Data("<rss></rss>".utf8), url)
    }
}
