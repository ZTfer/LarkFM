import Foundation
import Testing
import LarkFMCore
@testable import LarkFMInfrastructure

@Test func parseBasicRSSFixture() throws {
    let fixture = try fixtureDirectory("feed-basic-rss20")
    let data = try Data(contentsOf: fixture.appendingPathComponent("input.xml"))
    let expected = try loadExpectedFeed(fixture)
    let parsed = try RSSFeedParser.parse(data: data, fetchedAt: Date(timeIntervalSince1970: 0))
    assertFeedMatches(parsed, expected)
}

@Test func parseItunesDublinCoreFixture() throws {
    let fixture = try fixtureDirectory("feed-itunes-dc-ns")
    let data = try Data(contentsOf: fixture.appendingPathComponent("input.xml"))
    let expected = try loadExpectedFeed(fixture)
    let parsed = try RSSFeedParser.parse(data: data, fetchedAt: Date(timeIntervalSince1970: 0))
    assertFeedMatches(parsed, expected)
}

@Test func parseCDATAEmptyFixture() throws {
    let fixture = try fixtureDirectory("feed-cdata-empty")
    let data = try Data(contentsOf: fixture.appendingPathComponent("input.xml"))
    let expected = try loadExpectedFeed(fixture)
    let parsed = try RSSFeedParser.parse(data: data, fetchedAt: Date(timeIntervalSince1970: 0))
    assertFeedMatches(parsed, expected)
}

@Test func richShowNotesUseContentEncodedWhenDescriptionIsAbsent() throws {
    let data = Data("""
    <rss version="2.0" xmlns:content="http://purl.org/rss/1.0/modules/content/"><channel><title>Show</title>
      <item><guid>1</guid><link>https://example.test/episodes/1</link>
        <content:encoded><![CDATA[<h2>本期节目</h2><p>Read the <a href="/notes">notes</a>.</p>]]></content:encoded>
      </item>
      <item><guid>2</guid><description>Short description</description>
        <content:encoded><![CDATA[<p>Full notes</p>]]></content:encoded>
      </item>
    </channel></rss>
    """.utf8)
    let episodes = try RSSFeedParser.parse(data: data).episodes
    let first = try #require(episodes.first)
    let original = try #require(first.link.flatMap { URL(string: $0) })
    #expect(ShowNotesParser.blocks(from: first.summary, originalURL: original) == [
        .heading(level: 2, content: [ShowNoteInline("本期节目")]),
        .paragraph([ShowNoteInline("Read the "), ShowNoteInline("notes", link: URL(string: "https://example.test/notes")),
                    ShowNoteInline(".")]),
    ])
    #expect(episodes.last?.summary == "Short description")
}

@Test func parseBadDateUsesEnclosureIdentity() throws {
    let fixture = try fixtureDirectory("feed-bad-date")
    let data = try Data(contentsOf: fixture.appendingPathComponent("input.xml"))
    let expected = try loadExpectedFeed(fixture)
    let parsed = try RSSFeedParser.parse(data: data, fetchedAt: Date(timeIntervalSince1970: 0))
    assertFeedMatches(parsed, expected)
    #expect(parsed.episodes[0].pubDate == nil)
}

@Test func parseSkipsUnidentifiableItem() throws {
    let fixture = try fixtureDirectory("feed-unidentifiable-item")
    let data = try Data(contentsOf: fixture.appendingPathComponent("input.xml"))
    let expected = try loadExpectedFeed(fixture)
    let parsed = try RSSFeedParser.parse(data: data, fetchedAt: Date(timeIntervalSince1970: 0))
    assertFeedMatches(parsed, expected)
}

@Test func parseHTMLIsUnsupportedFeed() throws {
    let fixture = try fixtureDirectory("error-html")
    let data = try Data(contentsOf: fixture.appendingPathComponent("input.html"))
    #expect(throws: FeedContractError.unsupportedFeed) {
        try RSSFeedParser.parse(data: data)
    }
}

@Test func parseAtomIsUnsupportedFeed() throws {
    let fixture = try fixtureDirectory("error-atom")
    let data = try Data(contentsOf: fixture.appendingPathComponent("input.xml"))
    #expect(throws: FeedContractError.unsupportedFeed) {
        try RSSFeedParser.parse(data: data)
    }
}

@Test func parseMalformedXML() throws {
    let fixture = try fixtureDirectory("error-malformed-xml")
    let data = try Data(contentsOf: fixture.appendingPathComponent("input.xml"))
    #expect(throws: FeedContractError.malformedXML) {
        try RSSFeedParser.parse(data: data)
    }
}

// MARK: - Helpers

private func fixtureDirectory(_ id: String) throws -> URL {
    let root = try repositoryRoot()
    return root.appendingPathComponent("packages/contracts/feeds/native-v1/fixtures/\(id)")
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

private struct ExpectedFeed: Decodable {
    let title: String
    let link: String?
    let summary: String
    let author: String?
    let artworkURL: String?
    let episodes: [ExpectedEpisode]
    let skippedCount: Int
}

private struct ExpectedEpisode: Decodable {
    let title: String
    let episodeKey: String
    let identitySource: String
    let guid: String?
    let link: String?
    let enclosureURL: String?
    let pubDate: String?
    let durationMs: Int?
    let summary: String?
    let author: String?
}

private func loadExpectedFeed(_ fixture: URL) throws -> ExpectedFeed {
    let data = try Data(contentsOf: fixture.appendingPathComponent("expected.json"))
    return try JSONDecoder().decode(ExpectedFeed.self, from: data)
}

private func assertFeedMatches(_ parsed: ParsedFeed, _ expected: ExpectedFeed) {
    #expect(parsed.title == expected.title)
    #expect(parsed.link == expected.link)
    #expect(parsed.summary == expected.summary)
    #expect(parsed.author == expected.author)
    #expect(parsed.artworkURL == expected.artworkURL)
    #expect(parsed.skippedCount == expected.skippedCount)
    #expect(parsed.episodes.count == expected.episodes.count)
    for (episode, exp) in zip(parsed.episodes, expected.episodes) {
        #expect(episode.title == exp.title)
        #expect(episode.episodeKey.rawValue == exp.episodeKey)
        #expect(episode.episodeKey.source.rawValue == exp.identitySource)
        #expect(episode.guid == exp.guid)
        #expect(episode.link == exp.link)
        #expect(episode.enclosureURL == exp.enclosureURL)
        #expect(episode.durationMs == exp.durationMs)
        #expect(episode.summary == exp.summary)
        if let author = exp.author {
            #expect(episode.author == author)
        }
        if let pub = exp.pubDate {
            #expect(EpisodeKey.hashMaterialDate(episode.pubDate!) == pub)
        } else {
            #expect(episode.pubDate == nil)
        }
    }
}
