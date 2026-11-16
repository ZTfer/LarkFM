import Foundation

/// Identifies one play session. Stale AVPlayer callbacks must not update a newer session.
public struct PlaybackSessionID: Hashable, Sendable, Codable, CustomStringConvertible {
    public let rawValue: UUID

    public init(_ rawValue: UUID = UUID()) {
        self.rawValue = rawValue
    }

    public var description: String { rawValue.uuidString }
}
