import Foundation

/// Local search query history (Flutter SearchHistory parity). Newest first.
public enum SearchHistoryStore {
    public static let defaultsKey = "larkfm.searchHistory"
    public static let maxEntries = 20

    public static func list(defaults: UserDefaults = .standard) -> [String] {
        defaults.stringArray(forKey: defaultsKey) ?? []
    }

    public static func record(_ rawQuery: String, defaults: UserDefaults = .standard) {
        let trimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var items = list(defaults: defaults).filter { $0.caseInsensitiveCompare(trimmed) != .orderedSame }
        items.insert(trimmed, at: 0)
        if items.count > maxEntries {
            items = Array(items.prefix(maxEntries))
        }
        defaults.set(items, forKey: defaultsKey)
    }

    public static func remove(_ query: String, defaults: UserDefaults = .standard) {
        let next = list(defaults: defaults).filter { $0 != query }
        defaults.set(next, forKey: defaultsKey)
    }

    public static func clear(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: defaultsKey)
    }
}
