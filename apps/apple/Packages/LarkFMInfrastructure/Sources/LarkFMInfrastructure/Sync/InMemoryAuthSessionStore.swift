import Foundation
import LarkFMCore
import os

/// In-memory `AuthSessionStoring` for tests and non-Keychain hosts.
public final class InMemoryAuthSessionStore: AuthSessionStoring, @unchecked Sendable {
    private let lock = OSAllocatedUnfairLock<AuthSession?>(initialState: nil)

    public init() {}

    public func save(_ session: AuthSession) throws {
        lock.withLock { $0 = session }
    }

    public func load() throws -> AuthSession? {
        lock.withLock { $0 }
    }

    public func clear() throws {
        lock.withLock { $0 = nil }
    }
}
