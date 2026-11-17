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
        return lowerURL.hasPrefix("http://") || lowerURL.hasPrefix("https://")
    }

    public var trimmedBaseURL: String {
        url.hasSuffix("/") ? String(url.dropLast()) : url
    }
}
