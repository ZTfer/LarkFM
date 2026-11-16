import Foundation

public struct FeedFetchConfiguration: Sendable {
    public var timeout: TimeInterval
    public var maxResponseBytes: Int
    public var maxRedirects: Int

    public init(
        timeout: TimeInterval = 30,
        maxResponseBytes: Int = 5_000_000,
        maxRedirects: Int = 5
    ) {
        self.timeout = timeout
        self.maxResponseBytes = maxResponseBytes
        self.maxRedirects = maxRedirects
    }
}

public enum FeedFetchError: Error, Sendable, Equatable {
    case invalidResponse
    case httpStatus(Int)
    case responseTooLarge(Int)
    case tooManyRedirects
    case transport(String)
}
