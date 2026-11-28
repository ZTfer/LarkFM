import Foundation
import LarkFMCore
import Security

public protocol AuthSessionStoring: Sendable {
    func save(_ session: AuthSession) throws
    func load() throws -> AuthSession?
    func clear() throws
}

/// Stores auth session JSON in the macOS/iOS Keychain.
public struct KeychainSessionStore: AuthSessionStoring, Sendable {
    public var service: String
    public var account: String

    public init(
        service: String = "studio.mellowbit.larkfm",
        account: String = "supabase-session"
    ) {
        self.service = service
        self.account = account
    }

    public func save(_ session: AuthSession) throws {
        let payload = KeychainSessionPayload(session)
        let data = try JSONEncoder().encode(payload)
        let identity: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let updated = SecItemUpdate(
            identity as CFDictionary, [kSecValueData as String: data] as CFDictionary
        )
        if updated == errSecSuccess { return }
        guard updated == errSecItemNotFound else { throw SyncAuthError.keychain(updated) }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
        ]
        let status = SecItemAdd(query as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw SyncAuthError.keychain(status)
        }
    }

    public func load() throws -> AuthSession? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else {
            throw SyncAuthError.keychain(status)
        }
        let payload = try JSONDecoder().decode(KeychainSessionPayload.self, from: data)
        return payload.session
    }

    public func clear() throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw SyncAuthError.keychain(status)
        }
    }
}

private struct KeychainSessionPayload: Codable {
    var userID: String
    var email: String
    var accessToken: String
    var refreshToken: String
    var expiresAt: Date

    init(_ session: AuthSession) {
        userID = session.userID
        email = session.email
        accessToken = session.accessToken
        refreshToken = session.refreshToken
        expiresAt = session.expiresAt
    }

    var session: AuthSession {
        AuthSession(
            userID: userID,
            email: email,
            accessToken: accessToken,
            refreshToken: refreshToken,
            expiresAt: expiresAt
        )
    }
}

public enum SyncAuthError: Error, Sendable, Equatable {
    case notConfigured
    case sessionExpired
    case confirmEmail
    case invalidCallback
    case http(Int, String)
    case keychain(OSStatus)
    case decoding
}
