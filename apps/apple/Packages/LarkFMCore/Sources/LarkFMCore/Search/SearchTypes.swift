import Foundation

public struct SearchHit: Hashable, Sendable, Identifiable {
    public enum Kind: String, Hashable, Sendable, CaseIterable {
        case podcast
        case episode
    }

    public var id: String { "\(kind.rawValue)|\(feedKey.rawValue)|\(episodeKey?.rawValue ?? "")" }

    public let kind: Kind
    public let feedKey: FeedKey
    public let episodeKey: EpisodeKey?
    public let title: String
    public let subtitle: String?
    public let enclosureURL: String?
    public let durationMs: Int?
    public let episodeLink: String?

    public init(
        kind: Kind,
        feedKey: FeedKey,
        episodeKey: EpisodeKey? = nil,
        title: String,
        subtitle: String? = nil,
        enclosureURL: String? = nil,
        durationMs: Int? = nil,
        episodeLink: String? = nil
    ) {
        self.kind = kind
        self.feedKey = feedKey
        self.episodeKey = episodeKey
        self.title = title
        self.subtitle = subtitle
        self.enclosureURL = enclosureURL
        self.durationMs = durationMs
        self.episodeLink = episodeLink
    }
}

public struct SearchPage: Sendable {
    public let hits: [SearchHit]
    public let nextOffset: Int?

    public init(hits: [SearchHit] = [], nextOffset: Int? = nil) {
        self.hits = hits
        self.nextOffset = nextOffset
    }
}

public struct SearchRequest: Hashable, Sendable {
    public let rawQuery: String
    public let generation: UInt64
    public let limit: Int

    public init(rawQuery: String, generation: UInt64, limit: Int = 50) {
        self.rawQuery = rawQuery
        self.generation = generation
        self.limit = limit
    }

    public var normalizedQuery: String {
        rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

public protocol LocalSearching: Sendable {
    func search(_ request: SearchRequest) async throws -> [SearchHit]
}

public enum SearchMatching: Sendable {
    /// Chinese substring + Latin case-insensitive containment.
    public static func matches(title: String, query: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return false }
        return title.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }
}
