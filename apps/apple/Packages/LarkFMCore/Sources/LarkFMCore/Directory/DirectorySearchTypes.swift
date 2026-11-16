import Foundation

public struct DirectorySearchHit: Hashable, Sendable, Identifiable {
    public var id: String { collectionId ?? feedURL ?? title }

    public let collectionId: String?
    public let title: String
    public let feedURL: String?
    public let artworkURL: String?
    public let author: String?
    public let genre: String?

    public init(
        collectionId: String?,
        title: String,
        feedURL: String?,
        artworkURL: String? = nil,
        author: String? = nil,
        genre: String? = nil
    ) {
        self.collectionId = collectionId
        self.title = title
        self.feedURL = feedURL
        self.artworkURL = artworkURL
        self.author = author
        self.genre = genre
    }

    public var canSubscribe: Bool {
        guard let feedURL, let url = URL(string: feedURL) else { return false }
        return url.scheme == "http" || url.scheme == "https"
    }
}

public protocol PodcastDirectorySearching: Sendable {
    func search(term: String, limit: Int, country: String) async throws -> [DirectorySearchHit]
}
