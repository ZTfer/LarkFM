import Foundation

public enum FeedContractError: Error, Equatable, Sendable {
    case emptyURL
    case unsupportedScheme(String)
    case invalidURL(String)
    case unsupportedFeed
    case malformedXML
    case unidentifiableEpisode

    public var code: String {
        switch self {
        case .emptyURL: "empty-url"
        case .unsupportedScheme: "unsupported-scheme"
        case .invalidURL: "invalid-url"
        case .unsupportedFeed: "unsupported-feed"
        case .malformedXML: "malformed-xml"
        case .unidentifiableEpisode: "unidentifiable-episode"
        }
    }
}

/// native-v1 Feed URL normalization. See packages/contracts/feeds/native-v1/vectors/feed-key.json.
public enum FeedURLNormalizer: Sendable {
    public static func normalize(_ raw: String) throws -> URL {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw FeedContractError.emptyURL }

        let withScheme: String
        if trimmed.contains("://") {
            withScheme = trimmed
        } else {
            withScheme = "https://\(trimmed)"
        }

        guard var components = URLComponents(string: withScheme) else {
            throw FeedContractError.invalidURL(trimmed)
        }

        guard let scheme = components.scheme?.lowercased() else {
            throw FeedContractError.invalidURL(trimmed)
        }
        guard scheme == "http" || scheme == "https" else {
            throw FeedContractError.unsupportedScheme(scheme)
        }

        components.scheme = scheme
        components.fragment = nil
        guard let host = components.host, !host.isEmpty else { throw FeedContractError.invalidURL(trimmed) }
        components.host = host.lowercased()

        if let port = components.port {
            if (scheme == "http" && port == 80) || (scheme == "https" && port == 443) {
                components.port = nil
            }
        }

        guard let url = components.url else {
            throw FeedContractError.invalidURL(trimmed)
        }
        return url
    }

    public static func canonicalString(_ raw: String) throws -> String {
        try normalize(raw).absoluteString
    }
}
