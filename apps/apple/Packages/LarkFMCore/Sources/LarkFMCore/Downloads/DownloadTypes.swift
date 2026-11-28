import Foundation

public enum DownloadJobStatus: String, Hashable, Sendable, Codable {
    case pending
    case downloading
    case paused
    case failed
    case completed
}

public struct DownloadAssetSnapshot: Hashable, Sendable, Identifiable {
    public var id: String { compositeKey }
    public var compositeKey: String { "\(feedKey.rawValue)|\(episodeKey.rawValue)" }

    public let feedKey: FeedKey
    public let episodeKey: EpisodeKey
    public let title: String
    public let enclosureURL: String
    public let relativePath: String?
    public let byteSize: Int64?
    public let isValid: Bool
    public let updatedAt: Date

    public init(
        feedKey: FeedKey,
        episodeKey: EpisodeKey,
        title: String,
        enclosureURL: String,
        relativePath: String? = nil,
        byteSize: Int64? = nil,
        isValid: Bool = false,
        updatedAt: Date = Date()
    ) {
        self.feedKey = feedKey
        self.episodeKey = episodeKey
        self.title = title
        self.enclosureURL = enclosureURL
        self.relativePath = relativePath
        self.byteSize = byteSize
        self.isValid = isValid
        self.updatedAt = updatedAt
    }
}

public struct DownloadJobSnapshot: Hashable, Sendable, Identifiable {
    public var id: String { compositeKey }
    public var compositeKey: String { "\(feedKey.rawValue)|\(episodeKey.rawValue)" }

    public let feedKey: FeedKey
    public let episodeKey: EpisodeKey
    public let title: String
    public let enclosureURL: String
    public let status: DownloadJobStatus
    public let progress: Double
    public let errorMessage: String?
    public let updatedAt: Date

    public init(
        feedKey: FeedKey,
        episodeKey: EpisodeKey,
        title: String,
        enclosureURL: String,
        status: DownloadJobStatus,
        progress: Double = 0,
        errorMessage: String? = nil,
        updatedAt: Date = Date()
    ) {
        self.feedKey = feedKey
        self.episodeKey = episodeKey
        self.title = title
        self.enclosureURL = enclosureURL
        self.status = status
        self.progress = progress
        self.errorMessage = errorMessage
        self.updatedAt = updatedAt
    }
}

public struct BatchDownloadResult: Hashable, Sendable {
    public let added: Int
    public let alreadyPresent: Int
    public let failed: Int

    public init(added: Int, alreadyPresent: Int, failed: Int) {
        self.added = added
        self.alreadyPresent = alreadyPresent
        self.failed = failed
    }
}

public struct CleanupReport: Hashable, Sendable {
    public let removedFiles: Int
    public let skippedProtected: Int
    public let freedBytes: Int64
    public let failures: [String]

    public init(removedFiles: Int, skippedProtected: Int, freedBytes: Int64, failures: [String] = []) {
        self.removedFiles = removedFiles
        self.skippedProtected = skippedProtected
        self.freedBytes = freedBytes
        self.failures = failures
    }
}

public enum AutoDownloadLimit: Int, Hashable, Sendable, Codable, CaseIterable {
    case one = 1
    case two = 2
    case three = 3
    case five = 5
    case ten = 10
    case past24Hours = -1
    case past7Days = -7
    case past14Days = -14
    case past30Days = -30
    case all = 0

    public func eligibleEpisodes(_ episodes: [EpisodeSnapshot], now: Date = Date()) -> [EpisodeSnapshot] {
        let playable = episodes.filter {
            guard let raw = $0.enclosureURL, let url = URL(string: raw) else { return false }
            return url.host != nil && ["http", "https"].contains(url.scheme?.lowercased() ?? "")
        }.sorted {
            let lhs = $0.pubDate ?? .distantPast
            let rhs = $1.pubDate ?? .distantPast
            return lhs == rhs ? $0.id < $1.id : lhs > rhs
        }
        if self == .all { return playable }
        if rawValue > 0 { return Array(playable.filter { $0.pubDate != nil }.prefix(rawValue)) }
        let cutoff = now.addingTimeInterval(86_400 * Double(rawValue))
        return playable.filter { $0.pubDate.map { $0 >= cutoff } ?? false }
    }
}

public protocol DownloadRepository: Sendable {
    func listAssets() async throws -> [DownloadAssetSnapshot]
    func listJobs() async throws -> [DownloadJobSnapshot]
    func fetchAsset(feedKey: FeedKey, episodeKey: EpisodeKey) async throws -> DownloadAssetSnapshot?
    func upsertJob(_ job: DownloadJobSnapshot) async throws
    func upsertAsset(_ asset: DownloadAssetSnapshot) async throws
    func deleteJob(feedKey: FeedKey, episodeKey: EpisodeKey) async throws
    func deleteAsset(feedKey: FeedKey, episodeKey: EpisodeKey) async throws
    func removeAll(forFeedKey feedKey: FeedKey) async throws
}
