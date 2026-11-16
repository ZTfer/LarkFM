import Foundation

/// Enough identity to start playback and persist progress without holding SwiftData models.
public struct EpisodePlaybackIdentity: Hashable, Sendable, Identifiable {
    public var id: String { "\(feedKey.rawValue)|\(episodeKey.rawValue)" }

    public let feedKey: FeedKey
    public let episodeKey: EpisodeKey
    public let title: String
    public let enclosureURL: URL
    public let durationMs: Int?
    /// Optional verified local file (M4 downloads). M3 keeps nil → remote enclosure.
    public let localFileURL: URL?

    public init(
        feedKey: FeedKey,
        episodeKey: EpisodeKey,
        title: String,
        enclosureURL: URL,
        durationMs: Int? = nil,
        localFileURL: URL? = nil
    ) {
        self.feedKey = feedKey
        self.episodeKey = episodeKey
        self.title = title
        self.enclosureURL = enclosureURL
        self.durationMs = durationMs
        self.localFileURL = localFileURL
    }

    public var compositeKey: String { id }

    public var playbackURL: URL { localFileURL ?? enclosureURL }
}
