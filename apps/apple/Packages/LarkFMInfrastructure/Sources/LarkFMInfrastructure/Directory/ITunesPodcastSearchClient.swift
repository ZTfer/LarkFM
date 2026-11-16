import Foundation
import LarkFMCore

public enum DirectorySearchError: Error, Sendable, Equatable {
    case emptyTerm
    case network(String)
    case invalidResponse
}

public struct ITunesPodcastSearchClient: PodcastDirectorySearching {
    private let session: URLSession
    private let maxRetries: Int

    public init(session: URLSession = .shared, maxRetries: Int = 2) {
        self.session = session
        self.maxRetries = max(0, maxRetries)
    }

    public func search(term: String, limit: Int = 25, country: String = "US") async throws -> [DirectorySearchHit] {
        let trimmed = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw DirectorySearchError.emptyTerm }

        var components = URLComponents(string: "https://itunes.apple.com/search")!
        components.queryItems = [
            URLQueryItem(name: "term", value: trimmed),
            URLQueryItem(name: "media", value: "podcast"),
            URLQueryItem(name: "entity", value: "podcast"),
            URLQueryItem(name: "limit", value: String(max(1, min(limit, 50)))),
            URLQueryItem(name: "country", value: country),
        ]
        guard let url = components.url else { throw DirectorySearchError.invalidResponse }

        var lastError: Error?
        for _ in 0...maxRetries {
            do {
                var request = URLRequest(url: url)
                request.setValue("application/json", forHTTPHeaderField: "Accept")
                request.setValue("LarkFM/0.0.1", forHTTPHeaderField: "User-Agent")
                request.timeoutInterval = 20
                let (data, response) = try await session.data(for: request)
                guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                    throw DirectorySearchError.network("HTTP error")
                }
                return try Self.parse(data: data)
            } catch {
                lastError = error
            }
        }
        throw DirectorySearchError.network(String(describing: lastError ?? DirectorySearchError.network("unknown")))
    }

    public static func parse(data: Data) throws -> [DirectorySearchHit] {
        let json = try JSONSerialization.jsonObject(with: data)
        guard let root = json as? [String: Any],
              let results = root["results"] as? [[String: Any]] else {
            throw DirectorySearchError.invalidResponse
        }
        return results.compactMap { row in
            let title = (row["collectionName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !title.isEmpty else { return nil }
            let feedURL = row["feedUrl"] as? String
            let collectionId = row["collectionId"].map { "\($0)" }
            return DirectorySearchHit(
                collectionId: collectionId,
                title: title,
                feedURL: feedURL,
                artworkURL: row["artworkUrl600"] as? String ?? row["artworkUrl100"] as? String,
                author: row["artistName"] as? String,
                genre: row["primaryGenreName"] as? String
            )
        }
    }
}
