import Foundation

public enum PlaybackRateOption: Double, Hashable, Sendable, CaseIterable, Codable {
    case half = 0.5
    case threeQuarters = 0.75
    case one = 1.0
    case oneAndQuarter = 1.25
    case oneAndHalf = 1.5
    case oneAndThreeQuarters = 1.75
    case two = 2.0

    public static let `default`: PlaybackRateOption = .one
}

public enum SkipIntervalOption: Int, Hashable, Sendable, CaseIterable, Codable {
    case s10 = 10
    case s15 = 15
    case s30 = 30
    case s45 = 45
    case s60 = 60
}

public enum PlaybackSettings {
    public static let continuousPlayKey = "larkfm.continuousPlay"
    public static let skipBackKey = "larkfm.skipBackSeconds"
    public static let skipForwardKey = "larkfm.skipForwardSeconds"
    public static let volumeKey = "larkfm.playbackVolume"

    public static func volume(defaults: UserDefaults = .standard) -> Double {
        guard let value = defaults.object(forKey: volumeKey) as? Double, value.isFinite else { return 0.3 }
        return min(max(value, 0), 1)
    }

    public static func setVolume(_ value: Double, defaults: UserDefaults = .standard) {
        guard value.isFinite else { return }
        defaults.set(min(max(value, 0), 1), forKey: volumeKey)
    }

    public static let rateKey = "larkfm.playbackRate"

    public static func continuousPlay(defaults: UserDefaults = .standard) -> Bool {
        if defaults.object(forKey: continuousPlayKey) == nil { return true }
        return defaults.bool(forKey: continuousPlayKey)
    }

    public static func setContinuousPlay(_ value: Bool, defaults: UserDefaults = .standard) {
        defaults.set(value, forKey: continuousPlayKey)
    }

    private static let autoPlayUnplayedKey = "larkfm.autoPlayUnplayed"

    public static func autoPlayUnplayed(defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: autoPlayUnplayedKey)
    }

    public static func setAutoPlayUnplayed(_ value: Bool, defaults: UserDefaults = .standard) {
        defaults.set(value, forKey: autoPlayUnplayedKey)
    }

    public static func skipBackSeconds(defaults: UserDefaults = .standard) -> Int {
        let raw = defaults.integer(forKey: skipBackKey)
        return SkipIntervalOption(rawValue: raw)?.rawValue ?? 15
    }

    public static func setSkipBackSeconds(_ value: Int, defaults: UserDefaults = .standard) {
        defaults.set(value, forKey: skipBackKey)
    }

    public static func skipForwardSeconds(defaults: UserDefaults = .standard) -> Int {
        let raw = defaults.integer(forKey: skipForwardKey)
        return SkipIntervalOption(rawValue: raw)?.rawValue ?? 30
    }

    public static func setSkipForwardSeconds(_ value: Int, defaults: UserDefaults = .standard) {
        defaults.set(value, forKey: skipForwardKey)
    }

    public static func preferredRate(defaults: UserDefaults = .standard) -> Double {
        let raw = defaults.double(forKey: rateKey)
        return PlaybackRateOption(rawValue: raw)?.rawValue ?? 1.0
    }

    public static func setPreferredRate(_ value: Double, defaults: UserDefaults = .standard) {
        defaults.set(value, forKey: rateKey)
    }
}
