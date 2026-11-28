import Foundation

public struct FeedFetchConfiguration: Sendable {
    public var timeout: TimeInterval
    public var totalTimeout: TimeInterval
    public var retryDelays: [TimeInterval]
    public var maxResponseBytes: Int
    public var maxRedirects: Int

    public init(
        timeout: TimeInterval = 30,
        maxResponseBytes: Int = 5_000_000,
        maxRedirects: Int = 5,
        totalTimeout: TimeInterval = 45,
        retryDelays: [TimeInterval] = [1, 2]
    ) {
        self.timeout = timeout
        self.totalTimeout = totalTimeout
        self.retryDelays = retryDelays
        self.maxResponseBytes = maxResponseBytes
        self.maxRedirects = maxRedirects
    }
}

public enum FeedFetchError: Error, Sendable, Equatable {
    case invalidResponse
    case deadlineExceeded
    case retryAfter(status: Int, date: Date)
    case httpStatus(Int)
    case responseTooLarge(Int)
    case tooManyRedirects
    case transport(String)

    public var retryAt: Date? {
        if case .retryAfter(_, let date) = self { return date }
        return nil
    }
}

extension FeedFetchError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .invalidResponse: String(localized: "Invalid server response.")
        case .deadlineExceeded: String(localized: "The feed request timed out.")
        case .retryAfter(_, let date): String(localized: "Try again after \(date.formatted()).")
        case .httpStatus(let status): String(localized: "Server returned HTTP \(status).")
        case .responseTooLarge(let bytes): String(localized: "Response too large (\(bytes) bytes).")
        case .tooManyRedirects: String(localized: "Too many redirects.")
        case .transport(let message): String(localized: "Network error: \(message)")
        }
    }
}
