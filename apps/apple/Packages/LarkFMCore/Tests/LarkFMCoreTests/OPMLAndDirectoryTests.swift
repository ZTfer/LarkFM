import Foundation
import Testing
@testable import LarkFMCore

@Test func opmlRoundTripPreservesFeeds() throws {
    let document = OPMLDocument(outlines: [
        OPMLOutline(title: "Alpha", xmlURL: "https://example.com/a.xml"),
        OPMLOutline(title: "Beta", xmlURL: "https://example.com/b.xml"),
    ])
    let data = OPMLCodec.serialize(document)
    let parsed = try OPMLCodec.parse(data: data)
    #expect(parsed.outlines.count == 2)
    #expect(parsed.outlines.map(\.xmlURL).contains("https://example.com/a.xml"))
    #expect(parsed.outlines.map(\.title).contains("Beta"))
}

@Test func opmlRejectsEmptyAndInvalid() {
    #expect(throws: OPMLError.invalidXML) {
        try OPMLCodec.parse(data: Data("<not-xml".utf8))
    }
    #expect(throws: OPMLError.noFeeds) {
        try OPMLCodec.parse(data: Data("""
        <?xml version="1.0"?><opml version="2.0"><head><title>x</title></head><body></body></opml>
        """.utf8))
    }
}

@Test func directorySearchHitRequiresHTTPFeed() {
    let ok = DirectorySearchHit(
        collectionId: "1",
        title: "Show",
        feedURL: "https://cdn.example.com/feed.xml"
    )
    #expect(ok.canSubscribe)
    let bad = DirectorySearchHit(collectionId: "2", title: "Show", feedURL: nil)
    #expect(!bad.canSubscribe)
}
