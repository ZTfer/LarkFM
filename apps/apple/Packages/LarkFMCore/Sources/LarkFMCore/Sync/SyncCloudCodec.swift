import Foundation

/// Flutter `sync_mappers.dart` field names for PostgREST string-row transport.
public enum SyncCloudCodec: Sendable {
    // Podcast
    public static let id = "id"
    public static let title = "title"
    public static let author = "author"
    public static let description = "description"
    public static let isExplicit = "is_explicit"
    public static let language = "language"
    public static let lastUpdated = "last_updated"
    public static let updatedAt = "updated_at"
    public static let ownerEmail = "owner_email"
    public static let ownerName = "owner_name"
    public static let subtitle = "subtitle"
    public static let websiteURL = "website_url"
    public static let itunesID = "itunes_id"
    public static let itunesArtworkURL = "itunes_artwork_url"
    public static let rssURLs = "rss_urls"
    public static let keywords = "keywords"

    // Episode
    public static let audioURL = "audio_url"
    public static let enclosureURL = "enclosure_url" // legacy alias accepted on pull
    public static let guid = "guid"
    public static let link = "link"
    public static let duration = "duration"
    public static let pubDate = "pub_date"
    public static let podcastID = "podcast_id"
    public static let podcastItunesID = "podcast_itunes_id"
    public static let artworkURL = "artwork_url"

    // User state
    public static let episodeID = "episode_id"
    public static let episodeGuid = "episode_guid"
    public static let episodeItunesID = "episode_itunes_id"
    public static let podcastGuid = "podcast_guid"
    public static let subscribedAt = "subscribed_at"
    public static let lastUpdateTime = "last_update_time"
    public static let lastPlayedPositionMs = "last_played_position_ms"
    public static let playProgress = "play_progress"
    public static let isPlayed = "is_played"
    public static let playedDuration = "played_duration"
    public static let status = "status"
    public static let isDeleted = "is_deleted"
    public static let position = "position"
    public static let addedAt = "added_at"
    public static let userID = "user_id"

    public static func encodeJSONArray(_ values: [String]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: values),
              let text = String(data: data, encoding: .utf8)
        else { return "[]" }
        return text
    }

    public static func decodeJSONArray(_ raw: String?) -> [String] {
        guard let raw, let data = raw.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [Any]
        else { return [] }
        return obj.compactMap { $0 as? String }
    }

    public static func firstRSSURL(from row: [String: String]) -> String? {
        let encoded = row[rssURLs]
        let urls = decodeJSONArray(encoded)
        if let first = urls.first, !first.isEmpty { return first }
        // Native / older aliases
        if let feed = row["feed_url"], !feed.isEmpty { return feed }
        return nil
    }

    public static func formatDate(_ date: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.string(from: date)
    }

    public static func parseDate(_ raw: String?) -> Date? {
        guard let raw, !raw.isEmpty else { return nil }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = fractional.date(from: raw) { return d }
        return ISO8601DateFormatter().date(from: raw)
    }

    public static func parseBool(_ raw: String?) -> Bool? {
        guard let raw else { return nil }
        switch raw.lowercased() {
        case "true", "1": return true
        case "false", "0": return false
        default: return nil
        }
    }

    public static func parseInt(_ raw: String?) -> Int? {
        guard let raw, !raw.isEmpty else { return nil }
        return Int(raw)
    }

    public static func parseDouble(_ raw: String?) -> Double? {
        guard let raw, !raw.isEmpty else { return nil }
        return Double(raw)
    }
}
