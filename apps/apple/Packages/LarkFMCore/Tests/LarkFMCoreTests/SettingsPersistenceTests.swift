import Foundation
import Testing
@testable import LarkFMCore

@Test func playbackAndRefreshSettingsRoundTrip() {
    let suite = "larkfm.settings.test.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }

    PlaybackSettings.setContinuousPlay(false, defaults: defaults)
    PlaybackSettings.setSkipBackSeconds(30, defaults: defaults)
    PlaybackSettings.setSkipForwardSeconds(45, defaults: defaults)
    PlaybackSettings.setPreferredRate(1.5, defaults: defaults)
    RefreshSettings.save(.minutes120, to: defaults)
    AutoDownloadSettings.setEnabled(true, defaults: defaults)
    AutoDownloadSettings.setLimit(.five, defaults: defaults)
    DownloadPreferenceSettings.setDownloadOnFavorite(true, defaults: defaults)
    DownloadPreferenceSettings.setRemovePlayedDownloads(true, defaults: defaults)

    #expect(PlaybackSettings.continuousPlay(defaults: defaults) == false)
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
