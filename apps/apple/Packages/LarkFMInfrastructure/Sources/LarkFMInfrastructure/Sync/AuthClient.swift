import Foundation
import LarkFMCore
import os

public protocol AuthClient: Sendable {
    var isConfigured: Bool { get }
    var session: AuthSession? { get }
    func restore() async throws -> AuthSession?
    func signInEmail(email: String, password: String) async throws -> AuthSession
    func signUpEmail(email: String, password: String) async throws -> AuthSession
    func signOut() async throws
}

/// GoTrue password grant over HTTP (Flutter-compatible Supabase Auth).
public final class HTTPAuthClient: AuthClient, @unchecked Sendable {
    private let config: SupabaseConfig
    private let store: any AuthSessionStoring
    private let sessionState = OSAllocatedUnfairLock<AuthSession?>(initialState: nil)
    private let urlSession: URLSession

    public init(
        config: SupabaseConfig,
        store: any AuthSessionStoring,
        urlSession: URLSession = .shared
    ) {
        self.config = config
        self.store = store
        self.urlSession = urlSession
    }

    public var isConfigured: Bool { config.isConfigured }

    public var session: AuthSession? {
        sessionState.withLock { $0 }
    }

    public func restore() async throws -> AuthSession? {
        let loaded = try store.load()
        sessionState.withLock { $0 = loaded }
        return loaded
    }

    public func signInEmail(email: String, password: String) async throws -> AuthSession {
        try await passwordGrant(path: "/auth/v1/token?grant_type=password", email: email, password: password)
    }

    public func signUpEmail(email: String, password: String) async throws -> AuthSession {
        try await passwordGrant(path: "/auth/v1/signup", email: email, password: password)
    }

    public func signOut() async throws {
        sessionState.withLock { $0 = nil }
        try store.clear()
    }

    private func passwordGrant(path: String, email: String, password: String) async throws -> AuthSession {
        guard isConfigured else { throw SyncAuthError.notConfigured }
        var request = URLRequest(url: URL(string: config.trimmedBaseURL + path)!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(config.anonKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(config.anonKey)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "email": email,
            "password": password,
        ])

        let (data, response) = try await urlSession.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            throw SyncAuthError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw SyncAuthError.decoding
        }
        let user = json["user"] as? [String: Any]
        let userID = (user?["id"] as? String) ?? ""
        var userEmail = (user?["email"] as? String) ?? email
        if userEmail.isEmpty { userEmail = email }
        let access = (json["access_token"] as? String) ?? ""
        let refresh = (json["refresh_token"] as? String) ?? ""
        let expiresIn = json["expires_in"] as? Int ?? 3600
        let sess = AuthSession(
            userID: userID,
            email: userEmail,
            accessToken: access,
            refreshToken: refresh,
            expiresAt: Date().addingTimeInterval(TimeInterval(expiresIn))
        )
        sessionState.withLock { $0 = sess }
        try store.save(sess)
        return sess
    }
}

/// In-memory auth for contract tests.
public final class FakeAuthClient: AuthClient, @unchecked Sendable {
    private let sessionState = OSAllocatedUnfairLock<AuthSession?>(initialState: nil)
    public var isConfigured: Bool = true

    public init() {}

    public var session: AuthSession? {
        sessionState.withLock { $0 }
    }

    /// No persistent store — always `nil` so bootstrap restore cannot race with a later `signIn`.
    public func restore() async throws -> AuthSession? { nil }

    public func signInEmail(email: String, password: String) async throws -> AuthSession {
        let sess = AuthSession(userID: "user-1", email: email, accessToken: "tok")
        sessionState.withLock { $0 = sess }
        return sess
    }

    public func signUpEmail(email: String, password: String) async throws -> AuthSession {
        try await signInEmail(email: email, password: password)
    }

    public func signOut() async throws {
        sessionState.withLock { $0 = nil }
    }
}
