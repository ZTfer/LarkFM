import Foundation

/// Process-lifetime auto-refresh interval (F03). Stored in UserDefaults.
public enum RefreshInterval: String, Hashable, Sendable, Codable, CaseIterable {
    case off
    case minutes30 = "30"
    case minutes60 = "60"
    case minutes120 = "120"
    case minutes360 = "360"

    public var timeInterval: TimeInterval? {
        switch self {
        case .off: return nil
        case .minutes30: return 30 * 60
        case .minutes60: return 60 * 60
        case .minutes120: return 120 * 60
        case .minutes360: return 360 * 60
        }
    }

    public static let `default`: RefreshInterval = .minutes60
}

public enum RefreshSettings {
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
