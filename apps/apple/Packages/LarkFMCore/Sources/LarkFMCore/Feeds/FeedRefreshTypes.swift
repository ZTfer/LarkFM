import Foundation

public enum FeedRefreshPhase: Hashable, Sendable {
    case idle
    case refreshing
    case succeeded
    case failed(message: String)
    case deferred(until: Date)
    case staleDiscarded
}

public struct FeedRefreshOutcome: Hashable, Sendable {
    public let feedKey: FeedKey
    public let generation: UInt64
    public let phase: FeedRefreshPhase
    public let newEpisodes: Int

    public init(feedKey: FeedKey, generation: UInt64, phase: FeedRefreshPhase, newEpisodes: Int = 0) {
        self.feedKey = feedKey
        self.generation = generation
        self.phase = phase
        self.newEpisodes = newEpisodes
    }
}

public struct DeletePodcastResult: Hashable, Sendable {
    public let feedKey: FeedKey
    public let removedEpisodes: Int
    public let removedStates: Int
    public let removedAliases: Int
    public let incompleteMessage: String?

    public var isComplete: Bool { incompleteMessage == nil }

    public init(
        feedKey: FeedKey,
        removedEpisodes: Int,
        removedStates: Int,
        removedAliases: Int,
        incompleteMessage: String? = nil
    ) {
        self.feedKey = feedKey
        self.removedEpisodes = removedEpisodes
        self.removedStates = removedStates
        self.removedAliases = removedAliases
        self.incompleteMessage = incompleteMessage
    }
}
