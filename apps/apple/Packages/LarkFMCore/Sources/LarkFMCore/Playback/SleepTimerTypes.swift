import Foundation

public enum SleepTimerMode: Hashable, Sendable, Codable {
    case off
    case minutes(Int)
    case endOfEpisode

    public static let presets: [SleepTimerMode] = [
        .minutes(5), .minutes(10), .minutes(15), .minutes(30), .minutes(45), .minutes(60), .endOfEpisode,
    ]
}

public struct SleepTimerState: Hashable, Sendable, Codable {
    public let mode: SleepTimerMode
    public let firesAt: Date?

    public static let inactive = SleepTimerState(mode: .off, firesAt: nil)

    public init(mode: SleepTimerMode, firesAt: Date?) {
        self.mode = mode
        self.firesAt = firesAt
    }

    public var blocksContinuousPlay: Bool {
        switch mode {
        case .off: return false
        case .minutes, .endOfEpisode: return true
        }
    }
}
