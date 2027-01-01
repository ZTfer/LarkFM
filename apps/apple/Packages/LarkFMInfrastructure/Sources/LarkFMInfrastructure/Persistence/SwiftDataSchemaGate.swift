import Foundation

/// SwiftData registers `VersionedSchema` models process-wide by entity name.
/// Historical schemas reuse names such as `SubscriptionRecord` with different
/// properties. Concurrent `ModelContainer` creation can attach the wrong
/// `NSManagedObjectModel` to a store. Serialize container setup, and keep
/// historical containers from overlapping any other container open.
enum SwiftDataSchemaGate {
    private static let lock = NSRecursiveLock()

    static func withCurrentContainer<T>(_ body: () throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body()
    }

    static func withHistoricalSchema<T>(_ body: () throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body()
    }
}
