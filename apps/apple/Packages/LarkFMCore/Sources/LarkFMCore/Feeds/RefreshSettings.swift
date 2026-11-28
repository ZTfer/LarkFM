import Foundation

/// Process-lifetime auto-refresh interval (F03). Stored in UserDefaults.
public enum RefreshInterval: String, Hashable, Sendable, Codable, CaseIterable {
    case off
    case minutes30 = "30"
    case minutes60 = "60"
    case minutes120 = "120"
    case minutes180 = "180"
    case minutes360 = "360"
    case minutes720 = "720"
    case minutes1440 = "1440"

    public var timeInterval: TimeInterval? {
        Int(rawValue).map { TimeInterval($0 * 60) }
    }

    public static let `default`: RefreshInterval = .minutes60
}

public enum RefreshSettings {
    private static let restrictedNetworkKey = "larkfm.pauseRefreshOnRestrictedNetwork"

    public static func pauseOnRestrictedNetwork(defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: restrictedNetworkKey)
    }

    public static func setPauseOnRestrictedNetwork(_ enabled: Bool, defaults: UserDefaults = .standard) {
        defaults.set(enabled, forKey: restrictedNetworkKey)
    }

    private static let backgroundKey = "larkfm.backgroundRefresh"

    public static func backgroundEnabled(defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: backgroundKey) == nil || defaults.bool(forKey: backgroundKey)
    }

    public static func setBackgroundEnabled(_ enabled: Bool, defaults: UserDefaults = .standard) {
        defaults.set(enabled, forKey: backgroundKey)
    }

    public static let userDefaultsKey = "larkfm.refreshInterval"

    public static func load(from defaults: UserDefaults = .standard) -> RefreshInterval {
        guard let raw = defaults.string(forKey: userDefaultsKey),
              let value = RefreshInterval(rawValue: raw) else {
            return .default
        }
        return value
    }

    public static func save(_ interval: RefreshInterval, to defaults: UserDefaults = .standard) {
        defaults.set(interval.rawValue, forKey: userDefaultsKey)
    }
}
