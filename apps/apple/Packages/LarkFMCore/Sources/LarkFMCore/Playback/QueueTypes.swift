import Foundation

public struct QueueEntrySnapshot: Hashable, Sendable, Identifiable {
    public var id: String { compositeKey }
    public var compositeKey: String { "\(feedKey.rawValue)|\(episodeKey.rawValue)" }

    public let feedKey: FeedKey
    public let episodeKey: EpisodeKey
    public let title: String
    public let enclosureURL: String?
    public let durationMs: Int?
    public let sortIndex: Int
    public let addedAt: Date?

    public init(
        feedKey: FeedKey,
        episodeKey: EpisodeKey,
        title: String,
        enclosureURL: String? = nil,
        durationMs: Int? = nil,
        sortIndex: Int,
        addedAt: Date? = Date()
    ) {
        self.feedKey = feedKey
        self.episodeKey = episodeKey
        self.title = title
        self.enclosureURL = enclosureURL
        self.durationMs = durationMs
        self.sortIndex = sortIndex
        self.addedAt = addedAt
    }

    public var playbackIdentity: EpisodePlaybackIdentity? {
        guard let raw = enclosureURL, let url = URL(string: raw) else { return nil }
        return EpisodePlaybackIdentity(
            feedKey: feedKey,
            episodeKey: episodeKey,
            title: title,
            enclosureURL: url,
            durationMs: durationMs
        )
    }
}

public enum QueueInsertResult: Hashable, Sendable {
    case inserted
    case movedToFront
    case alreadyQueued
}

public protocol QueueRepository: Sendable {
    func listQueue() async throws -> [QueueEntrySnapshot]
    func playNext(_ entry: QueueEntrySnapshot) async throws -> QueueInsertResult
    func addToEnd(_ entry: QueueEntrySnapshot) async throws -> QueueInsertResult
    func remove(feedKey: FeedKey, episodeKey: EpisodeKey) async throws
    func move(fromOffsets: IndexSet, toOffset: Int) async throws
    func dequeueFront() async throws -> QueueEntrySnapshot?
    func removeAll(forFeedKey feedKey: FeedKey) async throws
}
