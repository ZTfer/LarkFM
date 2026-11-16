import Foundation

/// Stable relative path under Application Support audio root: `{sha256(feedKey|episodeKey)}.audio`.
public enum DownloadFileNaming: Sendable {
    public static func relativePath(feedKey: FeedKey, episodeKey: EpisodeKey) -> String {
        let material = "\(feedKey.rawValue)|\(episodeKey.rawValue)"
        let digest = CryptoHashing.sha256Hex(material)
        return "\(digest).audio"
    }

    public static func temporaryRelativePath(feedKey: FeedKey, episodeKey: EpisodeKey) -> String {
        relativePath(feedKey: feedKey, episodeKey: episodeKey) + ".partial"
    }
}
