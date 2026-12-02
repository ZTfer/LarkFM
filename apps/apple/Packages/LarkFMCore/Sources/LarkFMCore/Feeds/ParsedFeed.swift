import Foundation

public struct ParsedFeed: Hashable, Sendable {
    public let title: String
    public let link: String?
    public let summary: String
    public let author: String?
    public let artworkURL: String?
    public let episodes: [ParsedEpisode]
    public let skippedCount: Int
    public let fetchedAt: Date

    public init(
        title: String,
        link: String?,
        summary: String,
        author: String? = nil,
        artworkURL: String? = nil,
        episodes: [ParsedEpisode],
        skippedCount: Int,
        fetchedAt: Date = Date()
    ) {
        self.title = title
        self.link = link
        self.summary = summary
        self.author = author
        self.artworkURL = artworkURL
        self.episodes = episodes
        self.skippedCount = skippedCount
        self.fetchedAt = fetchedAt
    }
}

public struct ParsedEpisode: Hashable, Sendable, Identifiable {
    public var id: String { episodeKey.rawValue }

    public let episodeKey: EpisodeKey
    public let title: String
    public let guid: String?
    public let link: String?
    public let enclosureURL: String?
    public let pubDate: Date?
    public let durationMs: Int?
    public let summary: String?
    public let author: String?
    public let artworkURL: String?

    public init(
        episodeKey: EpisodeKey,
        title: String,
        guid: String? = nil,
        link: String? = nil,
        enclosureURL: String? = nil,
        pubDate: Date? = nil,
        durationMs: Int? = nil,
        summary: String? = nil,
        author: String? = nil,
        artworkURL: String? = nil
    ) {
        self.episodeKey = episodeKey
        self.title = title
        self.guid = guid
        self.link = link
        self.enclosureURL = enclosureURL
        self.pubDate = pubDate
        self.durationMs = durationMs
        self.summary = summary
        self.author = author
        self.artworkURL = artworkURL
    }

}
