import Foundation

public enum PersistenceError: Error, Sendable, Equatable {
    case storeUnavailable(String)
    case saveFailed(String)
    case notFound
    case duplicateRejected
}

/// Kept for call sites that previously used FeedURLNormalizationError.
public typealias FeedURLNormalizationError = FeedContractError
