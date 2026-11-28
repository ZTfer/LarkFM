import Foundation
import Testing
@testable import LarkFMCore

@Test func playbackAndRefreshSettingsRoundTrip() {
    let suite = "larkfm.settings.test.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }

    #expect(PlaybackSettings.autoPlayUnplayed(defaults: defaults) == false)
    PlaybackSettings.setContinuousPlay(false, defaults: defaults)
    PlaybackSettings.setAutoPlayUnplayed(true, defaults: defaults)
    PlaybackSettings.setSkipBackSeconds(30, defaults: defaults)
    PlaybackSettings.setSkipForwardSeconds(45, defaults: defaults)
    PlaybackSettings.setPreferredRate(1.5, defaults: defaults)
    RefreshSettings.save(.minutes120, to: defaults)
    AutoDownloadSettings.setEnabled(true, defaults: defaults)
    AutoDownloadSettings.setLimit(.five, defaults: defaults)
    DownloadPreferenceSettings.setDownloadOnFavorite(true, defaults: defaults)
    DownloadPreferenceSettings.setRemovePlayedDownloads(true, defaults: defaults)

    #expect(PlaybackSettings.continuousPlay(defaults: defaults) == false)
    #expect(PlaybackSettings.autoPlayUnplayed(defaults: defaults))
    #expect(PlaybackSettings.skipBackSeconds(defaults: defaults) == 30)
    #expect(PlaybackSettings.skipForwardSeconds(defaults: defaults) == 45)
    #expect(PlaybackSettings.preferredRate(defaults: defaults) == 1.5)
    #expect(RefreshSettings.load(from: defaults) == .minutes120)
    #expect(AutoDownloadSettings.enabled(defaults: defaults))
    #expect(AutoDownloadSettings.limit(defaults: defaults) == .five)
    #expect(DownloadPreferenceSettings.downloadOnFavorite(defaults: defaults))
    #expect(DownloadPreferenceSettings.removePlayedDownloads(defaults: defaults))
}

@Test func searchHistoryStoreKeepsNewestFirstAndCaps() {
    let suite = "larkfm.search.history.test.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }

    SearchHistoryStore.record("Alpha", defaults: defaults)
    SearchHistoryStore.record("Beta", defaults: defaults)
    SearchHistoryStore.record("alpha", defaults: defaults)
    #expect(SearchHistoryStore.list(defaults: defaults) == ["alpha", "Beta"])

    for i in 0..<30 {
        SearchHistoryStore.record("q\(i)", defaults: defaults)
    }
    #expect(SearchHistoryStore.list(defaults: defaults).count == SearchHistoryStore.maxEntries)
    #expect(SearchHistoryStore.list(defaults: defaults).first == "q29")

    SearchHistoryStore.remove("q29", defaults: defaults)
    #expect(!SearchHistoryStore.list(defaults: defaults).contains("q29"))
    SearchHistoryStore.clear(defaults: defaults)
    #expect(SearchHistoryStore.list(defaults: defaults).isEmpty)
}

@Test func macOSPlaybackAndDownloadDefaultsRespectExistingPreferences() throws {
    let suite = "larkfm.parity.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }

    #expect(PlaybackSettings.volume(defaults: defaults) == 0.3)
    PlaybackSettings.setVolume(0, defaults: defaults)
    #expect(PlaybackSettings.volume(defaults: defaults) == 0)
    PlaybackSettings.setVolume(1.5, defaults: defaults)
    #expect(PlaybackSettings.volume(defaults: defaults) == 1)
    #expect(AutoDownloadSettings.enabled(defaults: defaults))
    #expect(AutoDownloadSettings.limit(defaults: defaults) == .three)
    AutoDownloadSettings.setEnabled(false, defaults: defaults)
    AutoDownloadSettings.setLimit(.past7Days, defaults: defaults)
    #expect(!AutoDownloadSettings.enabled(defaults: defaults))
    #expect(AutoDownloadSettings.limit(defaults: defaults) == .past7Days)
}

@Test func autoDownloadPolicySelectsOnlyEligibleEpisodes() {
    let date = Date(timeIntervalSince1970: 1_800_000_000)
    let feed = FeedKey(rawValue: "feed")
    func episode(_ key: String, date: Date?, enclosure: String? = "https://example.test/audio.mp3") -> EpisodeSnapshot {
        EpisodeSnapshot(
            feedKey: feed, episodeKey: EpisodeKey(rawValue: key, source: .guid),
            title: key, pubDate: date, enclosureURL: enclosure
        )
    }
    let episodes = [
        episode("old", date: date.addingTimeInterval(-172_800)),
        episode("missing", date: nil),
        episode("invalid", date: date, enclosure: nil),
        episode("new", date: date),
    ]
    #expect(AutoDownloadLimit.one.eligibleEpisodes(episodes, now: date).map(\.id) == ["new"])
    #expect(AutoDownloadLimit.past24Hours.eligibleEpisodes(episodes, now: date).map(\.id) == ["new"])
    #expect(AutoDownloadLimit.all.eligibleEpisodes(episodes, now: date).map(\.id) == ["new", "old", "missing"])
    #expect(!PlaybackProgressPolicy.isFinished(positionMs: 299_999, durationMs: nil))
    #expect(PlaybackProgressPolicy.isFinished(positionMs: 285_000, durationMs: 300_000))
    #expect(PlaybackProgressPolicy.isFinished(positionMs: 241_000, durationMs: 301_000))
}
