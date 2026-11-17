import Foundation

/// Flutter-aligned download convenience toggles (UserDefaults).
public enum DownloadPreferenceSettings {
    public static let downloadOnFavoriteKey = "larkfm.downloadOnFavorite"
    public static let removePlayedDownloadsKey = "larkfm.removePlayedDownloads"

    public static func downloadOnFavorite(defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: downloadOnFavoriteKey)
    }

    public static func setDownloadOnFavorite(_ value: Bool, defaults: UserDefaults = .standard) {
        defaults.set(value, forKey: downloadOnFavoriteKey)
    }

    public static func removePlayedDownloads(defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: removePlayedDownloadsKey)
    }

    public static func setRemovePlayedDownloads(_ value: Bool, defaults: UserDefaults = .standard) {
        defaults.set(value, forKey: removePlayedDownloadsKey)
    }
}
