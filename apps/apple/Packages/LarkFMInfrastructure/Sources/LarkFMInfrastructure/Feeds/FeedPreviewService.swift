import Foundation
import LarkFMCore

public struct FeedPreview: Sendable {
    public let feedURL: URL
    public let originalURL: URL?
    public let feedKey: FeedKey
    public let parsed: ParsedFeed
    public let alreadySubscribed: Bool

    public init(feedURL: URL, feedKey: FeedKey, parsed: ParsedFeed, alreadySubscribed: Bool, originalURL: URL? = nil) {
        self.feedURL = feedURL
        self.originalURL = originalURL
        self.feedKey = feedKey
        self.parsed = parsed
        self.alreadySubscribed = alreadySubscribed
    }
}

public struct FeedDiscoveryChoices: Error, Sendable {
    public let urls: [URL]
}

public struct FeedPreviewService: Sendable {
    private let fetcher: any FeedFetching
    private let repository: any SubscriptionRepository

    public init(fetcher: any FeedFetching, repository: any SubscriptionRepository) {
        self.fetcher = fetcher
        self.repository = repository
    }

    /// Loads and parses a feed without writing a subscription.
    public func preview(rawURL: String) async throws -> FeedPreview {
        let normalized = try FeedURLNormalizer.normalize(rawURL)
        let (data, finalURL) = try await fetcher.fetchData(from: normalized)
        do {
            return try await makePreview(data: data, finalURL: finalURL, originalURL: normalized)
        } catch FeedContractError.unsupportedFeed {
            let choices = Self.discoveredFeeds(in: data, pageURL: finalURL)
            if choices.count > 1 { throw FeedDiscoveryChoices(urls: choices) }
            guard let candidate = choices.first else { throw FeedContractError.unsupportedFeed }
            let (feedData, feedURL) = try await fetcher.fetchData(from: candidate)
            return try await makePreview(data: feedData, finalURL: feedURL, originalURL: candidate)
        }
    }

    private func makePreview(data: Data, finalURL: URL, originalURL: URL) async throws -> FeedPreview {
        let parsed = try RSSFeedParser.parse(data: data)
        let originalKey = try await repository.resolveFeedKey(for: originalURL)
        let original = try await repository.fetchSubscription(feedKey: originalKey)
        let resolvedKey = try await repository.resolveFeedKey(for: finalURL)
        let existing = try await repository.fetchSubscription(feedKey: resolvedKey)
        return FeedPreview(
            feedURL: finalURL, feedKey: original?.feedKey ?? resolvedKey,
            parsed: parsed, alreadySubscribed: original?.status == .active || existing?.status == .active,
            originalURL: originalURL
        )
    }

    static func discoveredFeeds(in data: Data, pageURL: URL) -> [URL] {
        let html = String(decoding: data, as: UTF8.self)
            .replacingOccurrences(
                of: #"(?is)<!--.*?(?:-->|$)|<(script|style)\b[^>]*>.*?(?:</\1\s*>|$)"#,
                with: "", options: .regularExpression
            )
        let pattern = #"(?is)<(link|a)\b(?:[^>"']|"[^"]*"|'[^']*')*>"#
        let attributePattern = #"(?i)\b([a-z][a-z0-9:-]*)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))"#
        guard let linkPattern = try? NSRegularExpression(pattern: pattern),
              let attributes = try? NSRegularExpression(pattern: attributePattern) else { return [] }
        var declared: [URL] = []
        var fallback: [URL] = []
        var declaredSeen = Set<URL>()
        var fallbackSeen = Set<URL>()
        for match in linkPattern.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
            guard let range = Range(match.range, in: html),
                  let tagName = Range(match.range(at: 1), in: html) else { continue }
            let name = html[tagName].lowercased()
            let tag = String(html[range])
            var attrs: [String: String] = [:]
            for attr in attributes.matches(in: tag, range: NSRange(tag.startIndex..., in: tag)) {
                guard let key = Range(attr.range(at: 1), in: tag),
                      let value = (2...4).compactMap({ Range(attr.range(at: $0), in: tag) }).first else { continue }
                attrs[String(tag[key]).lowercased()] = String(tag[value])
            }
            guard let href = attrs["href"],
                  let resolved = URL(string: href.replacingOccurrences(of: "&amp;", with: "&"), relativeTo: pageURL),
                  let scheme = resolved.scheme?.lowercased(), scheme == "http" || scheme == "https",
                  resolved.host != nil, resolved.user == nil, resolved.password == nil,
                  let normalized = try? FeedURLNormalizer.normalize(resolved.absoluteURL.absoluteString)
            else { continue }

            let mimeType = attrs["type"]?.split(separator: ";").first?
                .trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if name == "link", mimeType == "application/rss+xml", declaredSeen.insert(normalized).inserted {
                declared.append(normalized)
            } else if name == "a", ["rss", "xml"].contains(normalized.pathExtension.lowercased()),
                      fallbackSeen.insert(normalized).inserted {
                fallback.append(normalized)
            }
        }
        return declared.isEmpty ? fallback : declared
    }
}
