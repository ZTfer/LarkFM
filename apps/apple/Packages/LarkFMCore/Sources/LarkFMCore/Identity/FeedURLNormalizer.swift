import Foundation

public enum FeedURLNormalizationError: Error, Equatable, Sendable {
    case empty
    case unsupportedScheme(String)
    case invalidURL(String)
}

/// Minimal URL cleanup for M1 persistence sample. Full native-v1 contract arrives in M2.
public enum FeedURLNormalizer: Sendable {
    public static func normalize(_ raw: String) throws -> URL {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw FeedURLNormalizationError.empty }

        let withScheme: String
        if trimmed.contains("://") {
            withScheme = trimmed
        } else {
            withScheme = "https://\(trimmed)"
        }

        guard var components = URLComponents(string: withScheme) else {
            throw FeedURLNormalizationError.invalidURL(trimmed)
        }

        guard let scheme = components.scheme?.lowercased() else {
            throw FeedURLNormalizationError.invalidURL(trimmed)
        }
        guard scheme == "http" || scheme == "https" else {
            throw FeedURLNormalizationError.unsupportedScheme(scheme)
        }

        components.scheme = scheme
        components.fragment = nil
        if let host = components.host {
            components.host = host.lowercased()
        }

        guard let url = components.url else {
            throw FeedURLNormalizationError.invalidURL(trimmed)
        }
        return url
    }
}
