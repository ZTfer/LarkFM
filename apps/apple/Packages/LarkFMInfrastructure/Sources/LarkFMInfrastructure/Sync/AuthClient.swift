import CryptoKit
import Foundation
import Security
import LarkFMCore
import os

public protocol AuthClient: Sendable {
    var isConfigured: Bool { get }
    var session: AuthSession? { get }
    func restore() async throws -> AuthSession?
    func validSession() async throws -> AuthSession?
    func signInEmail(email: String, password: String) async throws -> AuthSession
    func signUpEmail(email: String, password: String) async throws -> AuthSession
    func signOut() async throws
}

public extension AuthClient {
    func validSession() async throws -> AuthSession? { session }
}

/// Supabase Auth over the existing HTTP transport.
public actor HTTPAuthClient: AuthClient {
    private let config: SupabaseConfig
    private let store: any AuthSessionStoring
    private let sessionState = OSAllocatedUnfairLock<AuthSession?>(initialState: nil)
    private let urlSession: URLSession
    private var generation = 0
    private var refreshTask: Task<AuthSession, Error>?

    public init(
        config: SupabaseConfig,
        store: any AuthSessionStoring,
        urlSession: URLSession = .shared
    ) {
        self.config = config
        self.store = store
        self.urlSession = urlSession
    }

    public nonisolated var isConfigured: Bool { config.isConfigured }

    public nonisolated var session: AuthSession? {
        sessionState.withLock { $0 }
    }

    public func restore() async throws -> AuthSession? {
        guard isConfigured else { return nil }
        let loaded = try store.load()
        sessionState.withLock { $0 = loaded }
        return loaded
    }

    public func validSession() async throws -> AuthSession? {
        guard let current = session else { return nil }
        guard current.expiresAt.timeIntervalSinceNow < 60 else { return current }
        guard !current.refreshToken.isEmpty else { throw SyncAuthError.sessionExpired }
        if let refreshTask { return try await refreshTask.value }
        let attempt = generation
        let task = Task {
            do {
                let renewed = try await self.requestSession(
                    path: "/auth/v1/token?grant_type=refresh_token",
                    body: ["refresh_token": current.refreshToken]
                )
                guard renewed.userID == current.userID else { throw SyncAuthError.sessionExpired }
                try self.save(renewed, generation: attempt)
                return renewed
            } catch SyncAuthError.http(let status, _) where status == 400 || status == 401 || status == 403 {
                throw SyncAuthError.sessionExpired
            }
        }
        refreshTask = task
        defer { if generation == attempt { refreshTask = nil } }
        return try await task.value
    }

    public func signInEmail(email: String, password: String) async throws -> AuthSession {
        try await signIn(path: "/auth/v1/token?grant_type=password", body: ["email": email, "password": password])
    }

    public func signUpEmail(email: String, password: String) async throws -> AuthSession {
        try await signIn(path: "/auth/v1/signup", body: ["email": email, "password": password])
    }

    public func googleAuthorization(redirect: URL) throws -> (url: URL, verifier: String) {
        guard isConfigured,
              var components = URLComponents(string: config.trimmedBaseURL + "/auth/v1/authorize") else {
            throw SyncAuthError.notConfigured
        }
        var bytes = Data(count: 32)
        let result = bytes.withUnsafeMutableBytes { buffer in
            guard let address = buffer.baseAddress else { return errSecParam }
            return SecRandomCopyBytes(kSecRandomDefault, buffer.count, address)
        }
        guard result == errSecSuccess else { throw SyncAuthError.keychain(result) }
        let verifier = Self.base64URL(bytes)
        let challenge = Self.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
        components.queryItems = [
            URLQueryItem(name: "provider", value: "google"),
            URLQueryItem(name: "redirect_to", value: redirect.absoluteString),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "s256"),
        ]
        guard let url = components.url else { throw SyncAuthError.notConfigured }
        return (url, verifier)
    }

    public func exchangeGoogleCode(_ code: String, verifier: String) async throws -> AuthSession {
        try await signIn(
            path: "/auth/v1/token?grant_type=pkce",
            body: ["auth_code": code, "code_verifier": verifier]
        )
    }

    public func signOut() async throws {
        generation += 1
        refreshTask?.cancel()
        refreshTask = nil
        try store.clear()
        sessionState.withLock { $0 = nil }
    }

    private func signIn(path: String, body: [String: String]) async throws -> AuthSession {
        generation += 1
        refreshTask?.cancel()
        refreshTask = nil
        let attempt = generation
        let newSession = try await requestSession(path: path, body: body)
        try save(newSession, generation: attempt)
        return newSession
    }

    private func save(_ newSession: AuthSession, generation attempt: Int) throws {
        guard generation == attempt, !Task.isCancelled else { throw CancellationError() }
        try store.save(newSession)
        sessionState.withLock { $0 = newSession }
    }

    private func requestSession(path: String, body: [String: String]) async throws -> AuthSession {
        guard isConfigured, let url = URL(string: config.trimmedBaseURL + path) else {
            throw SyncAuthError.notConfigured
        }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(config.anonKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(config.anonKey)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await urlSession.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            throw SyncAuthError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw SyncAuthError.decoding
        }
        if path.hasSuffix("/signup"), json["access_token"] == nil {
            throw SyncAuthError.confirmEmail
        }
        guard let user = json["user"] as? [String: Any],
              let userID = user["id"] as? String, !userID.isEmpty,
              let access = json["access_token"] as? String, !access.isEmpty,
              let refresh = json["refresh_token"] as? String, !refresh.isEmpty else {
            throw SyncAuthError.decoding
        }
        return AuthSession(
            userID: userID, email: user["email"] as? String ?? body["email"] ?? "",
            accessToken: access, refreshToken: refresh,
            expiresAt: Date().addingTimeInterval(TimeInterval(json["expires_in"] as? Int ?? 3600))
        )
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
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
