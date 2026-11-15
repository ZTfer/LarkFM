import Foundation
import Testing
@testable import LarkFMCore

@Test func moduleNameIsStable() {
    #expect(LarkFMCoreModule.name == "LarkFMCore")
}

@Test func normalizerAddsHTTPSAndLowercasesHost() throws {
    let url = try FeedURLNormalizer.normalize("Example.COM/feed#frag")
    #expect(url.scheme == "https")
    #expect(url.host == "example.com")
    #expect(url.fragment == nil)
    #expect(url.path == "/feed")
}

@Test func normalizerRejectsUnsupportedScheme() {
    #expect(throws: FeedURLNormalizationError.unsupportedScheme("ftp")) {
        try FeedURLNormalizer.normalize("ftp://example.com/feed")
    }
}

@Test func feedKeyIsDerivedFromNormalizedURL() throws {
    let url = try FeedURLNormalizer.normalize("HTTPS://Example.com/Feed")
    let key = FeedKey.fromNormalizedURL(url)
    #expect(key.rawValue == url.absoluteString.lowercased())
}
