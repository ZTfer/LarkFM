import Foundation

enum PlaybackFormatting {
    private static let relativeFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter
    }()

    private static let fullRelativeFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return formatter
    }()

    static func relativeTime(from date: Date, now: Date = Date(), full: Bool = false) -> String {
        let formatter = full ? fullRelativeFormatter : relativeFormatter
        return formatter.localizedString(for: date, relativeTo: now)
    }

    static func longDate(_ date: Date) -> String {
        date.formatted(date: .long, time: .omitted)
    }

    /// Compact duration for play pills: `32 min`, `1 h`, `1.5 h`.
    static func shortDurationLabel(_ ms: Int) -> String {
        let totalSeconds = max(0, ms) / 1000
        let minutes = totalSeconds / 60
        if minutes < 60 {
            return "\(max(minutes, 1)) min"
        }
        let hours = Double(minutes) / 60.0
        if abs(hours - hours.rounded()) < 0.05 {
            return "\(Int(hours.rounded())) h"
        }
        return String(format: "%.1f h", hours)
    }

    static func clockLabel(_ ms: Int) -> String {
        let total = max(0, ms) / 1000
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%d:%02d", m, s)
    }

    static func episodeDurationLabel(_ ms: Int) -> String {
        let seconds = max(0, ms) / 1000
        let units: Set<Duration.UnitsFormatStyle.Unit> = seconds < 60 ? [.seconds] : [.hours, .minutes]
        return Duration.seconds(seconds).formatted(.units(
            allowed: units,
            width: .abbreviated,
            maximumUnitCount: 2
        ))
    }
}
