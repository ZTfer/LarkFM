import Foundation

/// Stable feed identity: SHA-256 hex of native-v1 canonical URL (UTF-8).
public struct FeedKey: Hashable, Sendable, Codable, CustomStringConvertible {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public static func fromNormalizedURL(_ url: URL) -> FeedKey {
        FeedKey(rawValue: CryptoHashing.sha256Hex(url.absoluteString))
    }

    public static func fromRawURLString(_ raw: String) throws -> FeedKey {
        let canonical = try FeedURLNormalizer.canonicalString(raw)
        return FeedKey(rawValue: CryptoHashing.sha256Hex(canonical))
    }

    public var description: String { rawValue }
}
