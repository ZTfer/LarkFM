import Foundation
import LarkFMCore

/// Disk layer for artwork bytes under Caches; regenerable data the system may purge.
public final class ArtworkDiskCache: Sendable {
    public let rootURL: URL

    public init(rootURL: URL) throws {
        self.rootURL = rootURL
        try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
    }

    public static func defaultCache() -> ArtworkDiskCache? {
        guard let caches = try? FileManager.default.url(
            for: .cachesDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        ) else { return nil }
        let root = caches
            .appendingPathComponent("LarkFM", isDirectory: true)
            .appendingPathComponent("artwork", isDirectory: true)
        return try? ArtworkDiskCache(rootURL: root)
    }

    public func data(for url: URL) -> Data? {
        try? Data(contentsOf: fileURL(for: url))
    }

    public func store(_ data: Data, for url: URL) throws {
        try data.write(to: fileURL(for: url), options: .atomic)
    }

    public func remove(for url: URL) {
        try? FileManager.default.removeItem(at: fileURL(for: url))
    }

    private func fileURL(for url: URL) -> URL {
        rootURL.appendingPathComponent(CryptoHashing.sha256Hex(url.absoluteString) + ".img")
    }
}