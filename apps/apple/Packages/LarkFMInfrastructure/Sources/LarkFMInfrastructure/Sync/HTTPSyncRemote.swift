import Foundation
import LarkFMCore

/// Live PostgREST client for sync/native-v1 (Flutter RemoteSyncDataSource parity).
public final class HTTPSyncRemote: SyncRemote, @unchecked Sendable {
    public static let pageSize = 1000
    public static let upsertChunkSize = 500

    private let config: SupabaseConfig
    private let accessToken: @Sendable () -> String?
    private let userID: @Sendable () -> String?
    private let urlSession: URLSession

    public init(
        config: SupabaseConfig,
        accessToken: @escaping @Sendable () -> String?,
        userID: @escaping @Sendable () -> String?,
        urlSession: URLSession = .shared
    ) {
        self.config = config
        self.accessToken = accessToken
        self.userID = userID
        self.urlSession = urlSession
    }

    public func ensureProfile(userID: String, email: String) async throws {
        _ = try await upsert(
            table: "profiles",
            rows: [["id": userID, "email": email]],
            onConflict: "id",
            preferReturn: false
        )
    }

    public func fetchPodcasts(updatedAfter since: Date?) async throws -> [[String: String]] {
        try await fetchAll(table: "podcasts", updatedColumn: "updated_at", since: since, userScoped: false)
    }

    public func fetchEpisodes(updatedAfter since: Date?) async throws -> [[String: String]] {
        try await fetchAll(table: "episodes", updatedColumn: "updated_at", since: since, userScoped: false)
    }

    public func fetchSubscriptions() async throws -> [[String: String]] {
        try await fetchAll(table: "user_podcast_subscriptions", updatedColumn: nil, since: nil, userScoped: true)
    }

    public func fetchPlaybackHistory(updatedAfter since: Date?) async throws -> [[String: String]] {
        try await fetchAll(
            table: "playback_history",
            updatedColumn: "last_update_time",
            since: since,
            userScoped: true
        )
    }

    public func fetchFavorites(updatedAfter since: Date?) async throws -> [[String: String]] {
        _ = since
        return try await fetchAll(table: "favorites", updatedColumn: nil, since: nil, userScoped: true)
    }

    public func fetchQueueItems() async throws -> [[String: String]] {
        try await fetchAll(table: "queue_items", updatedColumn: nil, since: nil, userScoped: true)
    }

    public func upsertPodcasts(_ rows: [[String: String]]) async throws -> [[String: String]] {
        guard !rows.isEmpty else { return [] }
        return try await upsert(table: "podcasts", rows: rows, onConflict: "itunes_id", preferReturn: true)
    }

    public func upsertEpisodes(_ rows: [[String: String]]) async throws -> [[String: String]] {
        guard !rows.isEmpty else { return [] }
        return try await upsert(table: "episodes", rows: rows, onConflict: "guid,podcast_id", preferReturn: true)
    }

    public func upsertSubscriptions(_ rows: [[String: String]]) async throws {
        guard !rows.isEmpty else { return }
        let uid = try requireUserID()
        let stamped = rows.map { row -> [String: String] in
            var copy = row
            copy["user_id"] = uid
            return copy
        }
        _ = try await upsert(
            table: "user_podcast_subscriptions",
            rows: stamped,
            onConflict: "user_id,podcast_id",
            preferReturn: false
        )
    }

    public func upsertPlaybackHistory(_ rows: [[String: String]]) async throws -> [[String: String]] {
        guard !rows.isEmpty else { return [] }
        let uid = try requireUserID()
        let stamped = rows.map { row -> [String: String] in
            var copy = row
            copy["user_id"] = uid
            return copy
        }
        return try await upsert(
            table: "playback_history",
            rows: stamped,
            onConflict: "user_id,episode_id",
            preferReturn: true
        )
    }

    public func upsertFavorites(_ rows: [[String: String]]) async throws -> [[String: String]] {
        guard !rows.isEmpty else { return [] }
        let uid = try requireUserID()
        let stamped = rows.map { row -> [String: String] in
            var copy = row
            copy["user_id"] = uid
            return copy
        }
        return try await upsert(
            table: "favorites",
            rows: stamped,
            onConflict: "user_id,episode_id",
            preferReturn: true
        )
    }

    public func upsertQueueItems(_ rows: [[String: String]]) async throws -> [[String: String]] {
        guard !rows.isEmpty else { return [] }
        let uid = try requireUserID()
        let stamped = rows.map { row -> [String: String] in
            var copy = row
            copy["user_id"] = uid
            return copy
        }
        return try await upsert(
            table: "queue_items",
            rows: stamped,
            onConflict: "user_id,episode_id",
            preferReturn: true
        )
    }

    public func deleteSubscription(id: String) async throws {
        let uid = try requireUserID()
        try await delete(table: "user_podcast_subscriptions", filters: [
            ("user_id", "eq.\(uid)"),
            ("podcast_id", "eq.\(id)"),
        ])
    }

    public func deleteFavorite(id: String) async throws {
        let uid = try requireUserID()
        try await delete(table: "favorites", filters: [
            ("user_id", "eq.\(uid)"),
            ("episode_id", "eq.\(id)"),
        ])
    }

    public func deleteQueueItem(id: String) async throws {
        let uid = try requireUserID()
        try await delete(table: "queue_items", filters: [
            ("user_id", "eq.\(uid)"),
            ("episode_id", "eq.\(id)"),
        ])
    }

    // MARK: - HTTP helpers

    private func requireUserID() throws -> String {
        guard let id = userID(), !id.isEmpty else { throw SyncAuthError.notConfigured }
        return id
    }

    private func fetchAll(
        table: String,
        updatedColumn: String?,
        since: Date?,
        userScoped: Bool
    ) async throws -> [[String: String]] {
        var all: [[String: String]] = []
        var offset = 0
        while true {
            var query: [URLQueryItem] = [
                URLQueryItem(name: "select", value: "*"),
                URLQueryItem(name: "order", value: "id.asc"),
                URLQueryItem(name: "offset", value: "\(offset)"),
                URLQueryItem(name: "limit", value: "\(Self.pageSize)"),
            ]
            if userScoped {
                let uid = try requireUserID()
                query.append(URLQueryItem(name: "user_id", value: "eq.\(uid)"))
            }
            if let updatedColumn, let since {
                query.append(URLQueryItem(name: updatedColumn, value: "gt.\(iso8601(since))"))
            }
            let page = try await get(table: table, query: query)
            all.append(contentsOf: page)
            if page.count < Self.pageSize { break }
            offset += page.count
        }
        return all
    }

    private func upsert(
        table: String,
        rows: [[String: String]],
        onConflict: String,
        preferReturn: Bool
    ) async throws -> [[String: String]] {
        var results: [[String: String]] = []
        var start = 0
        while start < rows.count {
            let end = min(start + Self.upsertChunkSize, rows.count)
            let chunk = Array(rows[start..<end])
            let objects = chunk.map { row -> [String: Any] in
                Dictionary(uniqueKeysWithValues: row.map { ($0.key, Self.jsonValue($0.value)) })
            }
            let data = try JSONSerialization.data(withJSONObject: objects)
            var request = try restRequest(path: "/rest/v1/\(table)", method: "POST")
            let prefer = preferReturn
                ? "resolution=merge-duplicates,return=representation"
                : "resolution=merge-duplicates,return=minimal"
            request.setValue(prefer, forHTTPHeaderField: "Prefer")
            var components = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!
            var items = components.queryItems ?? []
            items.append(URLQueryItem(name: "on_conflict", value: onConflict))
            components.queryItems = items
            request.url = components.url
            request.httpBody = data
            let (body, response) = try await urlSession.data(for: request)
            try throwIfNeeded(response, body: body)
            if preferReturn {
                results.append(contentsOf: try decodeRows(body))
            }
            start = end
        }
        return results
    }

    private func delete(table: String, filters: [(String, String)]) async throws {
        var request = try restRequest(path: "/rest/v1/\(table)", method: "DELETE")
        var components = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!
        components.queryItems = filters.map { URLQueryItem(name: $0.0, value: $0.1) }
        request.url = components.url
        request.setValue("return=minimal", forHTTPHeaderField: "Prefer")
        let (body, response) = try await urlSession.data(for: request)
        try throwIfNeeded(response, body: body)
    }

    private func get(table: String, query: [URLQueryItem]) async throws -> [[String: String]] {
        var request = try restRequest(path: "/rest/v1/\(table)", method: "GET")
        var components = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!
        components.queryItems = query
        request.url = components.url
        let (body, response) = try await urlSession.data(for: request)
        try throwIfNeeded(response, body: body)
        return try decodeRows(body)
    }

    private func restRequest(path: String, method: String) throws -> URLRequest {
        guard config.isConfigured else { throw SyncAuthError.notConfigured }
        guard let token = accessToken(), !token.isEmpty else { throw SyncAuthError.notConfigured }
        guard let url = URL(string: config.trimmedBaseURL + path) else { throw SyncAuthError.decoding }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(config.anonKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        return request
    }

    private func throwIfNeeded(_ response: URLResponse, body: Data) throws {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            throw SyncAuthError.http(status, String(data: body, encoding: .utf8) ?? "")
        }
    }

    private func decodeRows(_ data: Data) throws -> [[String: String]] {
        guard !data.isEmpty else { return [] }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw SyncAuthError.decoding
        }
        return json.map { row in
            Dictionary(uniqueKeysWithValues: row.compactMap { key, value in
                (key, Self.stringify(value))
            })
        }
    }

    private static func stringify(_ value: Any) -> String {
        switch value {
        case let s as String: return s
        case let n as NSNumber: return n.stringValue
        case let b as Bool: return b ? "true" : "false"
        case is NSNull: return ""
        case let arr as [Any]:
            if let data = try? JSONSerialization.data(withJSONObject: arr),
               let text = String(data: data, encoding: .utf8)
            {
                return text
            }
            return "[]"
        case let dict as [String: Any]:
            if let data = try? JSONSerialization.data(withJSONObject: dict),
               let text = String(data: data, encoding: .utf8)
            {
                return text
            }
            return "{}"
        default: return String(describing: value)
        }
    }

    private static func jsonValue(_ raw: String) -> Any {
        if raw == "true" { return true }
        if raw == "false" { return false }
        if (raw.hasPrefix("[") && raw.hasSuffix("]")) || (raw.hasPrefix("{") && raw.hasSuffix("}")) {
            if let data = raw.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data)
            {
                return obj
            }
        }
        if let int = Int(raw) { return int }
        if let double = Double(raw), raw.contains(".") { return double }
        return raw
    }

    private func iso8601(_ date: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.string(from: date)
    }
}
