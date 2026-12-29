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
    #expect(throws: FeedContractError.unsupportedScheme("ftp")) {
        try FeedURLNormalizer.normalize("ftp://example.com/feed")
    }
}

@Test func normalizerStripsDefaultPorts() throws {
    #expect(try FeedURLNormalizer.canonicalString("http://example.com:80/a") == "http://example.com/a")
    #expect(try FeedURLNormalizer.canonicalString("https://example.com:443/a") == "https://example.com/a")
    #expect(try FeedURLNormalizer.canonicalString("https://example.com:8443/a") == "https://example.com:8443/a")
}

@Test func ipv6FeedIdentitySurvivesNormalization() throws {
    let input = "HTTPS://[2001:DB8::A]:443/Feed#fragment"
    let url = try FeedURLNormalizer.normalize(input)
    #expect(url.absoluteString == "https://[2001:db8::a]/Feed")
    #expect(try FeedURLNormalizer.normalize(url.absoluteString) == url)
    #expect(try FeedKey.fromRawURLString(input) == FeedKey.fromNormalizedURL(url))
}

@Test func feedKeyVectorsMatchContract() throws {
    let root = try ContractPaths.repositoryRoot()
    let data = try Data(
        contentsOf: root
            .appendingPathComponent("packages/contracts/feeds/native-v1/vectors/feed-key.json")
    )
    let vectors = try JSONDecoder().decode(FeedKeyVectors.self, from: data)
    for item in vectors.cases {
        let normalized = try FeedURLNormalizer.canonicalString(item.input)
        #expect(normalized == item.normalized, "normalized mismatch for \(item.id)")
        let key = try FeedKey.fromRawURLString(item.input)
        #expect(key.rawValue == item.feedKey, "feedKey mismatch for \(item.id)")
    }
}

@Test func episodeKeyVectorsMatchContract() throws {
    let root = try ContractPaths.repositoryRoot()
    let data = try Data(
        contentsOf: root
            .appendingPathComponent("packages/contracts/feeds/native-v1/vectors/episode-key.json")
    )
    let vectors = try JSONDecoder().decode(EpisodeKeyVectors.self, from: data)
    for item in vectors.cases {
        let source = EpisodeIdentitySource(rawValue: item.source)!
        let key = EpisodeKey.fromMaterial(item.material, source: source)
        #expect(key.rawValue == item.episodeKey, "episodeKey mismatch for \(item.id)")
    }
}

@Test func episodeKeyPrefersGuid() {
    let key = EpisodeKey.resolve(
        guid: "guid-ep-1",
        link: "https://example.com/show/ep1",
        enclosureURL: "https://cdn.example.com/ep1.mp3",
        title: "Episode One",
        pubDate: Date()
    )
    #expect(key?.source == .guid)
    #expect(key?.rawValue == "8035d631b39c976dacbfe4df1f5cf9e4301de39a047e7cdd765f0aae82e6a99d")
}

@Test func urlNormalizeFixtureMatchesExpected() throws {
    let root = try ContractPaths.repositoryRoot()
    let fixture = root.appendingPathComponent(
        "packages/contracts/feeds/native-v1/fixtures/url-normalize-basic"
    )
    let expectedData = try Data(contentsOf: fixture.appendingPathComponent("expected.json"))
    let expected = try JSONDecoder().decode(URLNormalizeExpected.self, from: expectedData)
    let inputData = try Data(contentsOf: fixture.appendingPathComponent("input.json"))
    let input = try JSONDecoder().decode(URLNormalizeInput.self, from: inputData)

    for caseItem in input.cases {
        let expectation = expected.cases.first { $0.id == caseItem.id }!
        if let errorCode = expectation.error {
            do {
                _ = try FeedURLNormalizer.normalize(caseItem.raw)
                Issue.record("Expected error \(errorCode) for \(caseItem.id)")
            } catch let error as FeedContractError {
                #expect(error.code == errorCode)
            }
        } else {
            let normalized = try FeedURLNormalizer.canonicalString(caseItem.raw)
            #expect(normalized == expectation.normalized)
            let key = try FeedKey.fromRawURLString(caseItem.raw)
            #expect(key.rawValue == expectation.feedKey)
        }
    }
}

@Test func cloudEpisodeGUIDMatchesContract() throws {
    struct Vectors: Decodable {
        struct Item: Decodable {
            let guid: String?
            let link: String?
            let enclosure: String?
            let expected: String?
        }
        let cases: [Item]
    }
    let root = try ContractPaths.repositoryRoot()
    let data = try Data(contentsOf: root.appendingPathComponent(
        "packages/contracts/sync/native-v1/cases/episode-cloud-guid/expected.json"
    ))
    let vectors = try JSONDecoder().decode(Vectors.self, from: data)
    for item in vectors.cases {
        let episode = EpisodeSnapshot(
            feedKey: FeedKey(rawValue: "feed"),
            episodeKey: EpisodeKey(rawValue: "local-hash", source: .guid),
            title: "Episode", enclosureURL: item.enclosure, guid: item.guid, link: item.link
        )
        #expect(episode.cloudGUID == item.expected)
    }
}

// MARK: - Contract DTOs

private struct FeedKeyVectors: Decodable {
    let cases: [FeedKeyCase]
    struct FeedKeyCase: Decodable {
        let id: String
        let input: String
        let normalized: String
        let feedKey: String
    }
}

private struct EpisodeKeyVectors: Decodable {
    let cases: [EpisodeKeyCase]
    struct EpisodeKeyCase: Decodable {
        let id: String
        let source: String
        let material: String
        let episodeKey: String
    }
}

private struct URLNormalizeInput: Decodable {
    let cases: [Case]
    struct Case: Decodable {
        let id: String
        let raw: String
    }
}

private struct URLNormalizeExpected: Decodable {
    let cases: [Case]
    struct Case: Decodable {
        let id: String
        let error: String?
        let normalized: String?
        let feedKey: String?
    }
}

@Test func progressThrottleRequiresFiveSeconds() {
    let t0 = Date(timeIntervalSince1970: 1_000)
    #expect(PlaybackProgressPolicy.shouldThrottlePersist(now: t0, lastPersistedAt: nil))
    #expect(
        PlaybackProgressPolicy.shouldThrottlePersist(
            now: t0.addingTimeInterval(4.9),
            lastPersistedAt: t0
        ) == false
    )
    #expect(
        PlaybackProgressPolicy.shouldThrottlePersist(
            now: t0.addingTimeInterval(5),
            lastPersistedAt: t0
        )
    )
}

@Test func refreshIntervalDefaultIsSixtyMinutes() {
    #expect(RefreshInterval.default == .minutes60)
    #expect(RefreshInterval.minutes60.timeInterval == 3600)
    #expect(RefreshInterval.off.timeInterval == nil)
}

@Test func guidUpgradeFindsUniqueSecondaryMatch() {
    let linkKey = EpisodeKey.resolve(
        guid: nil,
        link: "https://example.com/ep",
        enclosureURL: nil,
        title: nil,
        pubDate: nil
    )!
    let existing = EpisodeIdentityUpgrade.ExistingEpisode(
        episodeKey: linkKey,
        guid: nil,
        link: "https://example.com/ep",
        enclosureURL: "https://cdn.example.com/ep.mp3",
        title: "Ep",
        pubDate: nil
    )
    let guidKey = EpisodeKey.resolve(
        guid: "g1",
        link: "https://example.com/ep",
        enclosureURL: "https://cdn.example.com/ep.mp3?sig=1",
        title: "Ep",
        pubDate: nil
    )!
    let incoming = ParsedEpisode(
        episodeKey: guidKey,
        title: "Ep",
        guid: "g1",
        link: "https://example.com/ep",
        enclosureURL: "https://cdn.example.com/ep.mp3?sig=1"
    )
    let match = EpisodeIdentityUpgrade.uniqueUpgradeCandidate(
        incoming: incoming,
        existing: [existing]
    )
    #expect(match?.episodeKey == linkKey)
}

enum ContractPaths {
    static func repositoryRoot(filePath: String = #filePath) throws -> URL {
        var url = URL(fileURLWithPath: filePath)
        for _ in 0..<10 {
            url.deleteLastPathComponent()
            let contracts = url.appendingPathComponent("packages/contracts/feeds/native-v1/vectors/feed-key.json")
            if FileManager.default.fileExists(atPath: contracts.path) {
                return url
            }
        }
        throw PersistenceError.notFound
    }
}

@Test func equivalentEpisodeLinksUseTheSameKey() {
    let a = EpisodeKey.resolve(
        guid: nil, link: "https://EXAMPLE.test:443/%65pisode%2f1?q=%7e",
        enclosureURL: nil, title: nil, pubDate: nil
    )
    let b = EpisodeKey.resolve(
        guid: nil, link: "https://example.test/episode%2F1?q=~",
        enclosureURL: nil, title: nil, pubDate: nil
    )
    #expect(a != nil)
    #expect(a == b)
}

@Test func completionThresholdChangesAfterFiveMinutes() {
    for (position, duration, expected) in [
        (284_999, 300_000, false), (285_000, 300_000, true),
        (240_000, 300_001, false), (240_001, 300_001, true),
        (0, 0, false), (-1, 1, false), (101, 100, false),
    ] {
        #expect(PlaybackProgressPolicy.isFinished(positionMs: position, durationMs: duration) == expected)
    }
    #expect(!PlaybackProgressPolicy.isFinished(positionMs: 500_000, durationMs: nil))
}
