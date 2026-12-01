import Foundation
import Testing
@testable import LarkFMCore

struct SyncConflictAndCodecTests {
    @Test func changedSinceMatchesFlutterRules() {
        #expect(SyncConflictPolicy.changedSince(cloudID: nil, updatedAt: Date(), since: Date()) == true)
        #expect(SyncConflictPolicy.changedSince(cloudID: "", updatedAt: Date(), since: Date()) == true)
        #expect(SyncConflictPolicy.changedSince(cloudID: "1", updatedAt: nil, since: Date()) == true)
        #expect(SyncConflictPolicy.changedSince(cloudID: "1", updatedAt: Date(), since: nil) == true)

        let since = Date(timeIntervalSince1970: 1_000)
        let older = Date(timeIntervalSince1970: 900)
        let newer = Date(timeIntervalSince1970: 1_100)
        #expect(SyncConflictPolicy.changedSince(cloudID: "1", updatedAt: older, since: since) == false)
        #expect(SyncConflictPolicy.changedSince(cloudID: "1", updatedAt: newer, since: since) == true)
    }

    @Test func cloudContentWinsStrictlyAfter() {
        let a = Date(timeIntervalSince1970: 10)
        let b = Date(timeIntervalSince1970: 20)
        #expect(SyncConflictPolicy.cloudContentWins(cloud: b, local: a) == true)
        #expect(SyncConflictPolicy.cloudContentWins(cloud: a, local: b) == false)
        #expect(SyncConflictPolicy.cloudContentWins(cloud: a, local: a) == false)
        #expect(SyncConflictPolicy.cloudContentWins(cloud: a, local: nil) == true)
        #expect(SyncConflictPolicy.cloudContentWins(cloud: nil, local: a) == false)
    }

    @Test func syntheticItunesIDRoundTrip() {
        let key = FeedKey(rawValue: "abc123")
        let itunes = SyncConflictPolicy.syntheticItunesID(for: key)
        #expect(itunes == "fk:abc123")
        #expect(SyncConflictPolicy.feedKey(fromSyntheticItunesID: itunes) == key)
        #expect(SyncConflictPolicy.feedKey(fromSyntheticItunesID: "lfm:\(key.rawValue)") == key)
        #expect(SyncConflictPolicy.feedKey(fromSyntheticItunesID: "real-itunes") == nil)
    }

    @Test func rssURLsJSONRoundTrip() {
        let encoded = SyncCloudCodec.encodeJSONArray(["https://example.com/feed.xml"])
        #expect(encoded == "[\"https:\\/\\/example.com\\/feed.xml\"]" || encoded.contains("example.com/feed.xml"))
        let urls = SyncCloudCodec.decodeJSONArray(encoded)
        #expect(urls == ["https://example.com/feed.xml"])

        let fromRow = SyncCloudCodec.firstRSSURL(from: [
            SyncCloudCodec.rssURLs: encoded,
        ])
        #expect(fromRow == "https://example.com/feed.xml")

        let legacy = SyncCloudCodec.firstRSSURL(from: ["feed_url": "https://legacy.example/rss"])
        #expect(legacy == "https://legacy.example/rss")
    }

    @Test func podcastPushFieldNamesMatchFlutterMapper() {
        // Spot-check required keys used by SyncLocalBridge / Flutter podcastToCloudMap.
        #expect(SyncCloudCodec.itunesID == "itunes_id")
        #expect(SyncCloudCodec.rssURLs == "rss_urls")
        #expect(SyncCloudCodec.lastUpdated == "last_updated")
        #expect(SyncCloudCodec.audioURL == "audio_url")
        #expect(SyncCloudCodec.duration == "duration")
        #expect(SyncCloudCodec.lastPlayedPositionMs == "last_played_position_ms")
        #expect(SyncCloudCodec.playProgress == "play_progress")
    }

    @Test func parseDateAndBoolBoundaries() {
        #expect(SyncCloudCodec.parseBool("true") == true)
        #expect(SyncCloudCodec.parseBool("1") == true)
        #expect(SyncCloudCodec.parseBool("false") == false)
        #expect(SyncCloudCodec.parseBool("0") == false)
        #expect(SyncCloudCodec.parseBool("maybe") == nil)
        #expect(SyncCloudCodec.parseDate(nil) == nil)
        #expect(SyncCloudCodec.parseDate("") == nil)
        let stamped = SyncCloudCodec.formatDate(Date(timeIntervalSince1970: 1_700_000_000))
        #expect(SyncCloudCodec.parseDate(stamped)?.timeIntervalSince1970 == 1_700_000_000)
        #expect(SyncCloudCodec.parseInt("42") == 42)
        #expect(SyncCloudCodec.parseDouble("0.5") == 0.5)
    }
}
