import Foundation
import LarkFMCore

public enum DownloadFileStoreError: Error, Sendable, Equatable {
    case rootUnavailable
    case writeFailed(String)
    case missingSource
    case spaceInsufficient
}

/// Managed audio files under Application Support / test root. Stores relative paths only in DB.
public final class DownloadFileStore: Sendable {
    public let rootURL: URL

    public init(rootURL: URL) throws {
        self.rootURL = rootURL
        try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
    }

    public static func applicationSupportRoot() throws -> DownloadFileStore {
        let support = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let root = support
            .appendingPathComponent("LarkFM", isDirectory: true)
            .appendingPathComponent("audio", isDirectory: true)
        return try DownloadFileStore(rootURL: root)
    }

    public static func temporaryRoot() throws -> DownloadFileStore {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("LarkFM-audio-\(UUID().uuidString)", isDirectory: true)
        return try DownloadFileStore(rootURL: root)
    }

    public func absoluteURL(relativePath: String) -> URL {
        rootURL.appendingPathComponent(relativePath)
    }

    public func temporaryURL(feedKey: FeedKey, episodeKey: EpisodeKey) -> URL {
        absoluteURL(relativePath: DownloadFileNaming.temporaryRelativePath(
            feedKey: feedKey,
            episodeKey: episodeKey
        ))
    }

    public func finalRelativePath(feedKey: FeedKey, episodeKey: EpisodeKey) -> String {
        DownloadFileNaming.relativePath(feedKey: feedKey, episodeKey: episodeKey)
    }

    public func fileExists(relativePath: String) -> Bool {
        FileManager.default.fileExists(atPath: absoluteURL(relativePath: relativePath).path)
    }

    public func byteSize(relativePath: String) -> Int64? {
        let url = absoluteURL(relativePath: relativePath)
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey]),
              let size = values.fileSize else { return nil }
        return Int64(size)
    }

    /// Atomically move a completed temp file into the stable relative path.
    public func commitTemporary(
        feedKey: FeedKey,
        episodeKey: EpisodeKey,
        from temporaryURL: URL
    ) throws -> (relativePath: String, byteSize: Int64) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: temporaryURL.path) else {
            throw DownloadFileStoreError.missingSource
        }
        let relative = finalRelativePath(feedKey: feedKey, episodeKey: episodeKey)
        let destination = absoluteURL(relativePath: relative)
        try fm.createDirectory(
            at: destination.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        if fm.fileExists(atPath: destination.path) {
            try fm.removeItem(at: destination)
        }
        do {
            try fm.moveItem(at: temporaryURL, to: destination)
        } catch {
            let ns = error as NSError
            if ns.domain == NSPOSIXErrorDomain && ns.code == ENOSPC {
                throw DownloadFileStoreError.spaceInsufficient
            }
            throw DownloadFileStoreError.writeFailed(String(describing: error))
        }
        let size = byteSize(relativePath: relative) ?? 0
        return (relative, size)
    }

    public func removeRelativePath(_ relativePath: String) throws {
        let url = absoluteURL(relativePath: relativePath)
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
    }

    public func removeTemporary(feedKey: FeedKey, episodeKey: EpisodeKey) {
        let url = temporaryURL(feedKey: feedKey, episodeKey: episodeKey)
        try? FileManager.default.removeItem(at: url)
    }

    public func listRelativeFiles() -> [String] {
        guard let items = try? FileManager.default.contentsOfDirectory(atPath: rootURL.path) else {
            return []
        }
        return items.filter { $0.hasSuffix(".audio") || $0.hasSuffix(".partial") }
    }
}
