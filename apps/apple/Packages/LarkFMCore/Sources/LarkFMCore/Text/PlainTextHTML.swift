import Foundation

/// Strips simple HTML tags/entities for safe plain-text display (no script execution).
public enum PlainTextHTML: Sendable {
    // List rows re-strip the same summaries on every body pass; memoize to keep regex work off the scroll path.
    // NSCache is documented thread-safe; the SDK does not mark it Sendable.
    nonisolated(unsafe) static let cache: NSCache<NSString, NSString> = {
        let cache = NSCache<NSString, NSString>()
        cache.countLimit = 512
        cache.totalCostLimit = 8 * 1024 * 1024
        return cache
    }()

    public static func strip(_ raw: String?) -> String {
        guard let raw, !raw.isEmpty else { return "" }
        let key = raw as NSString
        if let hit = cache.object(forKey: key) { return hit as String }
        var text = raw
        // Line breaks
        text = text.replacingOccurrences(of: #"(?i)<br\s*/?>"#, with: "\n", options: .regularExpression)
        text = text.replacingOccurrences(of: #"(?i)</p>"#, with: "\n", options: .regularExpression)
        // Drop tags
        text = text.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
        // Common entities
        let entities: [(String, String)] = [
            ("&nbsp;", " "),
            ("&amp;", "&"),
            ("&lt;", "<"),
            ("&gt;", ">"),
            ("&quot;", "\""),
            ("&#39;", "'"),
            ("&apos;", "'"),
        ]
        for (entity, value) in entities {
            text = text.replacingOccurrences(of: entity, with: value)
        }
        text = text.replacingOccurrences(of: #"&#(\d+);"#, with: "", options: .regularExpression)
        let result = text
            .replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        cache.setObject(result as NSString, forKey: key, cost: raw.utf16.count)
        return result
    }
}
