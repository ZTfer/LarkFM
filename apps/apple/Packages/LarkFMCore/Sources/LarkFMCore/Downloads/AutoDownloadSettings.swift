import Foundation

/// Global default auto-download policy (per-subscription can override).
public enum AutoDownloadSettings {
    public static let enabledKey = "larkfm.autoDownloadEnabled"
    public static let limitKey = "larkfm.autoDownloadLimit"

    public static func enabled(defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: enabledKey) == nil || defaults.bool(forKey: enabledKey)
    }

    public static func setEnabled(_ value: Bool, defaults: UserDefaults = .standard) {
        defaults.set(value, forKey: enabledKey)
    }

    public static func limit(defaults: UserDefaults = .standard) -> AutoDownloadLimit {
        guard let raw = defaults.object(forKey: limitKey) as? Int else { return .three }
        return AutoDownloadLimit(rawValue: raw) ?? .three
    }

    public static func setLimit(_ value: AutoDownloadLimit, defaults: UserDefaults = .standard) {
        defaults.set(value.rawValue, forKey: limitKey)
    }
}
