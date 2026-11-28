import Foundation
import LarkFMCore

public protocol FeedFetching: Sendable {
    func fetchData(from url: URL) async throws -> (Data, URL)
}

public struct URLSessionFeedFetcher: FeedFetching {
    private let configuration: FeedFetchConfiguration
    private let session: URLSession

    public init(
        configuration: FeedFetchConfiguration = FeedFetchConfiguration(),
        session: URLSession? = nil
    ) {
        self.configuration = configuration
        if let session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = configuration.timeout
            config.timeoutIntervalForResource = configuration.timeout
            config.httpMaximumConnectionsPerHost = 4
            config.httpShouldSetCookies = false
            self.session = URLSession(configuration: config)
        }
    }

    public func fetchData(from url: URL) async throws -> (Data, URL) {
        var current = url
        var redirects = 0

        while true {
            let (data, response): (Data, URLResponse)
            do {
                (data, response) = try await session.data(from: current)
            } catch {
                throw FeedFetchError.transport(String(describing: error))
            }

            guard let http = response as? HTTPURLResponse else {
                throw FeedFetchError.invalidResponse
            }

            if (300...399).contains(http.statusCode),
               let location = http.value(forHTTPHeaderField: "Location"),
               let next = URL(string: location, relativeTo: current)?.absoluteURL {
                redirects += 1
                if redirects > configuration.maxRedirects {
                    throw FeedFetchError.tooManyRedirects
                }
                current = next
                continue
            }

            guard (200...299).contains(http.statusCode) else {
                throw FeedFetchError.httpStatus(http.statusCode)
            }
            if data.count > configuration.maxResponseBytes {
                throw FeedFetchError.responseTooLarge(data.count)
            }
            let finalURL = http.url ?? current
            return (data, try FeedURLNormalizer.normalize(finalURL.absoluteString))
        }
    }
}
