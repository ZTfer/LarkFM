import Foundation

public struct SupabaseConfig: Sendable, Equatable {
    public static let urlDefaultsKey = "larkfm.supabaseURL"
    public static let anonKeyDefaultsKey = "larkfm.supabaseAnonKey"

    public var url: String
    public var anonKey: String

    public init(url: String = "", anonKey: String = "") {
        self.url = url.trimmingCharacters(in: .whitespacesAndNewlines)
        self.anonKey = anonKey.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func fromEnvironment(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> SupabaseConfig {
        SupabaseConfig(
            url: environment["SUPABASE_URL"] ?? "",
            anonKey: environment["SUPABASE_ANON_KEY"] ?? ""
        )
    }

    /// Env first, then UserDefaults (GUI apps rarely inherit shell env).
    public static func load(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        defaults: UserDefaults = .standard
    ) -> SupabaseConfig {
        let env = fromEnvironment(environment: environment)
        if env.isConfigured { return env }
        return SupabaseConfig(
            url: defaults.string(forKey: urlDefaultsKey) ?? "",
            anonKey: defaults.string(forKey: anonKeyDefaultsKey) ?? ""
        )
    }

    public static func save(_ config: SupabaseConfig, defaults: UserDefaults = .standard) {
        defaults.set(config.url, forKey: urlDefaultsKey)
        defaults.set(config.anonKey, forKey: anonKeyDefaultsKey)
    }

    public var isConfigured: Bool {
        guard !url.isEmpty, !anonKey.isEmpty else { return false }
        let lowerURL = url.lowercased()
        let lowerKey = anonKey.lowercased()
        if lowerURL.contains("your_project") || lowerURL.contains("placeholder") { return false }
        if lowerKey.contains("your_") || lowerKey.contains("placeholder") { return false }
        guard let parts = URLComponents(string: url), let host = parts.host?.lowercased(),
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil else { return false }
        return parts.scheme?.lowercased() == "https"
            || (parts.scheme?.lowercased() == "http" && ["localhost", "127.0.0.1", "[::1]"].contains(host))
    }

    var projectIdentity: String {
        guard var parts = URLComponents(string: trimmedBaseURL) else { return trimmedBaseURL }
        parts.scheme = parts.scheme?.lowercased()
        parts.host = parts.host?.lowercased()
        if (parts.scheme == "https" && parts.port == 443) || (parts.scheme == "http" && parts.port == 80) {
            parts.port = nil
        }
        return parts.string ?? trimmedBaseURL
    }

    func recognizesIssuer(of token: String) -> Bool {
        let segments = token.split(separator: ".")
        guard segments.count == 3 else { return false }
        var encoded = segments[1].replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        encoded += String(repeating: "=", count: (4 - encoded.count % 4) % 4)
        guard let data = Data(base64Encoded: encoded),
              let payload = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        return payload["iss"] as? String == projectIdentity + "/auth/v1"
    }

    public var trimmedBaseURL: String {
        url.hasSuffix("/") ? String(url.dropLast()) : url
    }
}
