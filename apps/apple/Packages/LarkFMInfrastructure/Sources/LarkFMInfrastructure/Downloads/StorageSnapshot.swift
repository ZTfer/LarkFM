import Foundation
import LarkFMCore

/// One disk scan supplies both list modes and the usage bar. Partial files
/// occupy audio space but aren't playable downloads.
public struct StorageSnapshot: Sendable {
    public struct Episode: Identifiable, Sendable {
        public let asset: DownloadAssetSnapshot
        public let bytes: Int64
        public var id: String { asset.id }
    }

    public struct Podcast: Identifiable, Sendable {
        public let id: FeedKey
        public let episodes: [Episode]
        public let bytes: Int64
    }

    public let audio: Int64
    public let artwork: Int64
    public let other: Int64
    public var total: Int64 { audio + artwork + other }
    public let episodes: [Episode]
    public let podcasts: [Podcast]

    init(assets: [DownloadAssetSnapshot], files: DownloadFileStore, artworkBytes: Int64, storeURL: URL?) {
        let sizes = files.listRelativeFiles().reduce(into: [String: Int64]()) { sizes, path in
            sizes[path] = files.byteSize(relativePath: path)
        }
        audio = sizes.values.reduce(0, +)
        artwork = artworkBytes
        other = Self.libraryBytes(at: storeURL)

        episodes = assets.compactMap { asset -> Episode? in
            guard asset.isValid, let path = asset.relativePath, let bytes = sizes[path] else { return nil }
            return Episode(asset: asset, bytes: bytes)
        }.sorted { $0.bytes == $1.bytes ? $0.id < $1.id : $0.bytes > $1.bytes }
        podcasts = Dictionary(grouping: episodes, by: { $0.asset.feedKey }).map { key, items in
            Podcast(id: key, episodes: items, bytes: items.reduce(0) { $0 + $1.bytes })
        }.sorted { $0.bytes == $1.bytes ? $0.id.rawValue < $1.id.rawValue : $0.bytes > $1.bytes }
    }

    // Count only the open library and its sidecars, never other profiles or quarantined stores.
    private static func libraryBytes(at url: URL?) -> Int64 {
        guard let url else { return 0 }
        let files = [url, URL(fileURLWithPath: url.path + "-wal"), URL(fileURLWithPath: url.path + "-shm"),
                     FeedRefreshMetadataStore.fileURL(forStore: url)]
        return files.reduce(0) { sum, file in
            let values = try? file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            return sum + (values?.isRegularFile == true ? Int64(values?.fileSize ?? 0) : 0)
        }
    }
}
