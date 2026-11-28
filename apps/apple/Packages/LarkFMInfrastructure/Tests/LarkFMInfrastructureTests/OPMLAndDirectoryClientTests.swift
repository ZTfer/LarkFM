import Foundation
import Testing
@testable import LarkFMCore
@testable import LarkFMInfrastructure

@Test func iTunesSearchJSONParsesHitsAndSkipsMissingTitle() throws {
    let json = """
    {
      "resultCount": 2,
      "results": [
        {
          "collectionId": 1,
          "collectionName": "Alpha Show",
          "feedUrl": "https://example.com/a.xml",
          "artworkUrl600": "https://example.com/a.jpg",
          "artistName": "Host"
        },
        {
          "collectionId": 2,
          "collectionName": "No Feed",
          "artistName": "Host"
        },
        {
          "collectionId": 3,
          "collectionName": "   ",
          "feedUrl": "https://example.com/blank.xml"
        }
      ]
    }
    """.data(using: .utf8)!

    let hits = try ITunesPodcastSearchClient.parse(data: json)
    #expect(hits.count == 2)
    #expect(hits[0].title == "Alpha Show")
    #expect(hits[0].canSubscribe)
    #expect(!hits[1].canSubscribe)
}

@Test @MainActor func opmlImportPlanDedupesNormalizedURLs() async throws {
    let store = try PersistenceStore.open(PersistenceStoreConfiguration(inMemory: true))
    let repository = store.makeSubscriptionRepository()
    let service = OPMLImportService(repository: repository, fetcher: StubFeedFetcher())
    let opml = """
    <?xml version="1.0" encoding="UTF-8"?>
    <opml version="2.0">
    <head><title>Test</title></head>
    <body>
      <outline type="rss" text="One" xmlUrl="https://example.com/feed.xml" />
      <outline type="rss" text="Dup" xmlUrl="https://example.com/feed.xml" />
      <outline type="rss" text="Two" xmlUrl="http://example.com/other.xml" />
    </body>
    </opml>
    """.data(using: .utf8)!

    let plan = try await service.buildPlan(from: opml)
    #expect(plan.count == 2)
    #expect(plan.allSatisfy { !$0.alreadySubscribed })
}

@Test @MainActor func opmlExportContainsActiveFeedURLs() async throws {
    let store = try PersistenceStore.open(PersistenceStoreConfiguration(inMemory: true))
    let repository = store.makeSubscriptionRepository()
    let feedURL = try FeedURLNormalizer.normalize("https://example.com/active.xml")
    let parsed = ParsedFeed(
        title: "Active",
        link: nil,
        summary: "",
        author: nil,
        artworkURL: nil,
        episodes: [],
        skippedCount: 0
    )
    _ = try await repository.confirmSubscribe(feedURL: feedURL, parsed: parsed)
    let data = try await OPMLImportService(repository: repository).exportActiveSubscriptions()
    let document = try OPMLCodec.parse(data: data)
    #expect(document.outlines.contains { $0.xmlURL.contains("active.xml") })
}

private struct StubFeedFetcher: FeedFetching {
    func fetchData(from url: URL) async throws -> (Data, URL) {
        let xml = """
        <?xml version="1.0"?>
        <rss version="2.0"><channel><title>Stub</title></channel></rss>
        """
        return (Data(xml.utf8), url)
    }
}


@Test func webpageDiscoveryResolvesAndDeduplicatesRSSLinks() throws {
    let page = try #require(URL(string: "https://example.org/show/index.html"))
    let html = """
    <!doctype html><html><head>
    <link href='../one.xml?x=1&amp;y=2' type='application/rss+xml' rel='alternate'>
    <LINK REL="alternate" TYPE="application/rss+xml" HREF="/one.xml?x=1&amp;y=2">
    <link rel=alternate type=application/rss+xml href=https://elsewhere.example/two.xml>
    <link rel=alternate type=application/rss+xml href=javascript:bad>
    </head></html>
    """
    #expect(FeedPreviewService.discoveredFeeds(in: Data(html.utf8), pageURL: page).map(\.absoluteString) == [
        "https://example.org/one.xml?x=1&y=2", "https://elsewhere.example/two.xml"
    ])
}


@Test func webpageRSSFallbackPrefersDeclaredFeedsAndIgnoresHiddenMarkup() throws {
    let page = try #require(URL(string: "https://example.org/show/index.html"))
    let fallback = """
    <html><head><script>const sample = '<a href="/script.xml">sample</a>';</script></head>
    <body><!-- <a href="/hidden.xml">ignore</a> -->
    <a href="../feed.XML?view=raw"> feed </a><a href="/feed.XML?view=raw#intro"> duplicate </a>
    <a href="/second.rss"> second </a><a href="/page?next=sample.xml"> unrelated </a>
    </body></html>
    """
    #expect(FeedPreviewService.discoveredFeeds(in: Data(fallback.utf8), pageURL: page).map(\.absoluteString) == [
        "https://example.org/feed.XML?view=raw", "https://example.org/second.rss"
    ])
    let declared = fallback.replacingOccurrences(of: "</head>", with: """
        <link type="application/rss+xml" href="/explicit-feed"></head>
        """)
    #expect(FeedPreviewService.discoveredFeeds(in: Data(declared.utf8), pageURL: page).map(\.absoluteString) == [
        "https://example.org/explicit-feed"
    ])
}
