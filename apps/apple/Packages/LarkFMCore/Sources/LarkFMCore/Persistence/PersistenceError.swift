import Foundation

public enum PersistenceError: Error, Sendable, Equatable {
    case storeUnavailable(String)
    case saveFailed(String)
    case notFound
    case duplicateRejected
}
