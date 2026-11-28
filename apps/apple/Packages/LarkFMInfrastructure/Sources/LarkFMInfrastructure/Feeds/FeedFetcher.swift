import Foundation
import LarkFMCore

public struct FeedHTTPValidators: Codable, Equatable, Sendable {
    public let etag: String?
    public let lastModified: String?

    public init(etag: String? = nil, lastModified: String? = nil) {
        self.etag = etag
        self.lastModified = lastModified
    }

    public var isEmpty: Bool { etag == nil && lastModified == nil }
}

public struct FeedConditionalRequest: Sendable {
    public let resourceURL: URL
    public let validators: FeedHTTPValidators

    public init(resourceURL: URL, validators: FeedHTTPValidators) {
        self.resourceURL = resourceURL
        self.validators = validators
    }
}

public enum FeedFetchResponse: Sendable {
    case body(Data, finalURL: URL, validators: FeedHTTPValidators)
    case notModified(finalURL: URL, validators: FeedHTTPValidators, wasConditional: Bool)
}

public enum FeedFetchMode: Sendable {
    case foreground
    case scheduled
}

public protocol FeedFetching: Sendable {
    func fetchData(from url: URL) async throws -> (Data, URL)
    func fetchRefresh(
        from url: URL, conditional: FeedConditionalRequest?, mode: FeedFetchMode
    ) async throws -> FeedFetchResponse
}

public extension FeedFetching {
    func fetchRefresh(
        from url: URL, conditional: FeedConditionalRequest?, mode: FeedFetchMode
    ) async throws -> FeedFetchResponse {
        let (data, finalURL) = try await fetchData(from: url)
        return .body(data, finalURL: finalURL, validators: FeedHTTPValidators())
    }
}

/// Keep redirects in the fetcher so each hop gets its own headers and shares the deadline.
private final class FeedRedirectDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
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
            config.urlCache = nil
            self.session = URLSession(configuration: config)
        }
    }

    public func fetchData(from url: URL) async throws -> (Data, URL) {
        let response = try await fetchRefresh(from: url, conditional: nil, mode: .foreground)
        guard case .body(let data, let finalURL, _) = response else { throw FeedFetchError.invalidResponse }
        return (data, finalURL)
    }

    public func fetchRefresh(
        from url: URL, conditional: FeedConditionalRequest?, mode: FeedFetchMode
    ) async throws -> FeedFetchResponse {
        try Task.checkCancellation()
        let clock = ContinuousClock()
        let budget = Duration.seconds(configuration.totalTimeout)
        let deadline = clock.now.advanced(by: budget)
        return try await withThrowingTaskGroup(of: FeedFetchResponse.self) { group in
            group.addTask {
                try await fetchWithRetries(from: url, conditional: conditional, mode: mode, deadline: deadline)
            }
            group.addTask {
                try await clock.sleep(until: deadline)
                throw FeedFetchError.deadlineExceeded
            }
            defer { group.cancelAll() }
            guard let response = try await group.next() else { throw CancellationError() }
            try Task.checkCancellation()
            return response
        }
    }

    private func fetchWithRetries(
        from url: URL, conditional: FeedConditionalRequest?, mode: FeedFetchMode,
        deadline: ContinuousClock.Instant
    ) async throws -> FeedFetchResponse {
        let clock = ContinuousClock()
        let delays = mode == .scheduled ? [] : Array(configuration.retryDelays.prefix(2))
        var retry = 0
        while true {
            try Task.checkCancellation()
            do {
                return try await fetchAttempt(from: url, conditional: conditional, deadline: deadline)
            } catch {
                try Task.checkCancellation()
                guard retry < delays.count, Self.isRetryable(error) else { throw Self.publicError(error) }
                let retryAfter = (error as? FeedFetchError)?.retryAt?.timeIntervalSinceNow
                let delaySeconds = max(0, retryAfter ?? delays[retry])
                guard delaySeconds < configuration.totalTimeout else { throw Self.publicError(error) }
                let delay = Duration.seconds(delaySeconds)
                guard clock.now.advanced(by: delay) < deadline else { throw Self.publicError(error) }
                retry += 1
                try await clock.sleep(for: delay)
            }
        }
    }

    private func fetchAttempt(
        from url: URL, conditional: FeedConditionalRequest?, deadline: ContinuousClock.Instant
    ) async throws -> FeedFetchResponse {
        var current = try Self.checkedURL(url)
        var redirects = 0
        var seen: Set<URL> = [current]
        let clock = ContinuousClock()

        while true {
            try Task.checkCancellation()
            let remaining = clock.now.duration(to: deadline)
            guard remaining > .zero else { throw FeedFetchError.deadlineExceeded }
            let seconds = Double(remaining.components.seconds) + Double(remaining.components.attoseconds) / 1e18
            var request = URLRequest(
                url: current, cachePolicy: .reloadIgnoringLocalCacheData,
                timeoutInterval: min(configuration.timeout, seconds)
            )
            let validators = conditional?.resourceURL == current ? conditional?.validators : nil
            request.setValue(validators?.etag, forHTTPHeaderField: "If-None-Match")
            request.setValue(validators?.lastModified, forHTTPHeaderField: "If-Modified-Since")

            let (data, response) = try await session.data(for: request, delegate: FeedRedirectDelegate())
            try Task.checkCancellation()
            guard let http = response as? HTTPURLResponse else { throw FeedFetchError.invalidResponse }
            if [301, 302, 303, 307, 308].contains(http.statusCode) {
                guard let location = http.value(forHTTPHeaderField: "Location"),
                      let url = URL(string: location, relativeTo: current)?.absoluteURL else {
                    throw FeedFetchError.invalidResponse
                }
                let next = try Self.checkedURL(url)
                redirects += 1
                guard redirects <= configuration.maxRedirects, seen.insert(next).inserted else {
                    throw FeedFetchError.tooManyRedirects
                }
                current = next
                continue
            }

            let finalURL = try Self.checkedURL(http.url ?? current)
            let received = FeedHTTPValidators(
                etag: Self.nonemptyHeader("ETag", in: http),
                lastModified: Self.nonemptyHeader("Last-Modified", in: http)
            )
            if http.statusCode == 304 {
                return .notModified(finalURL: finalURL, validators: received,
                                    wasConditional: finalURL == current && validators?.isEmpty == false)
            }
            guard (200...299).contains(http.statusCode) else {
                if [429, 503].contains(http.statusCode),
                   let raw = http.value(forHTTPHeaderField: "Retry-After"),
                   let date = Self.retryAfterDate(raw, now: Date()) {
                    throw FeedFetchError.retryAfter(status: http.statusCode, date: date)
                }
                throw FeedFetchError.httpStatus(http.statusCode)
            }
            guard http.statusCode != 206 else { throw FeedFetchError.invalidResponse }
            guard data.count <= configuration.maxResponseBytes else {
                throw FeedFetchError.responseTooLarge(data.count)
            }
            return .body(data, finalURL: finalURL, validators: received)
        }
    }

    private static func checkedURL(_ url: URL) throws -> URL {
        guard let host = url.host, !host.isEmpty, url.user == nil, url.password == nil,
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            throw FeedFetchError.invalidResponse
        }
        return try FeedURLNormalizer.normalize(url.absoluteString)
    }

    private static func nonemptyHeader(_ key: String, in response: HTTPURLResponse) -> String? {
        guard let value = response.value(forHTTPHeaderField: key), !value.isEmpty else { return nil }
        return value
    }

    static func retryAfterDate(_ header: String, now: Date) -> Date? {
        let value = header.trimmingCharacters(in: .whitespacesAndNewlines)
        if !value.isEmpty, value.utf8.allSatisfy({ (48...57).contains($0) }) {
            guard let seconds = Int(value) else { return .distantFuture }
            return now.addingTimeInterval(Double(seconds))
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        for format in ["EEE, dd MMM yyyy HH:mm:ss 'GMT'", "EEEE, dd-MMM-yy HH:mm:ss 'GMT'", "EEE MMM d HH:mm:ss yyyy"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: value) { return max(now, date) }
        }
        return nil
    }

    private static func isRetryable(_ error: Error) -> Bool {
        switch error {
        case FeedFetchError.httpStatus(let status):
            [408, 429, 500, 502, 503, 504].contains(status)
        case FeedFetchError.retryAfter:
            true
        case let error as URLError:
            error.code == .timedOut || error.code == .networkConnectionLost
        default:
            false
        }
    }

    private static func publicError(_ error: Error) -> Error {
        guard let networkError = error as? URLError else { return error }
        if networkError.code == .cancelled { return CancellationError() }
        return FeedFetchError.transport(networkError.localizedDescription)
    }
}
