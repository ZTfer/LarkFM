import Foundation

/// Stable feed identity derived from a normalized feed URL.
/// Full native-v1 hashing rules land in M2; M1 uses a deterministic placeholder.
public struct FeedKey: Hashable, Sendable, Codable, CustomStringConvertible {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    /// M1 sample: normalize whitespace/scheme then use the absolute string as the key material.
    public static func fromNormalizedURL(_ url: URL) -> FeedKey {
        FeedKey(rawValue: url.absoluteString.lowercased())
    }

    public var description: String { rawValue }
}
