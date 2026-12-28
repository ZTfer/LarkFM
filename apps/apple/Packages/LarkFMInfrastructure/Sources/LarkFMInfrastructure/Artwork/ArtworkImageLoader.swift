import CoreGraphics
import Foundation
import ImageIO

/// Serves downsampled artwork thumbnails so list scrolling never decodes full-size images on the main thread.
public actor ArtworkImageLoader {
    public static let shared = ArtworkImageLoader()
    public static let diskCacheDidChange = Notification.Name("LarkFM.artworkDiskCacheDidChange")

    public enum LoaderError: Error {
        case httpStatus(Int)
        case decodingFailed
    }

    private let session: URLSession
    private let diskCache: ArtworkDiskCache?
    private let cache = NSCache<NSString, CGImage>()
    private var inFlight: [String: Task<CGImage, any Error>] = [:]

    public init(
        session: URLSession = .shared,
        diskCache: ArtworkDiskCache? = ArtworkDiskCache.defaultCache()
    ) {
        self.session = session
        self.diskCache = diskCache
        cache.countLimit = 256
    }

    public func image(for url: URL, maxPixelSize: Int) async throws -> CGImage {
        let key = "\(url.absoluteString)|\(maxPixelSize)"
        let cacheKey = key as NSString
        if let hit = cache.object(forKey: cacheKey) { return hit }
        if let existing = inFlight[key] { return try await existing.value }
        let task = Task { try await self.load(url: url, maxPixelSize: maxPixelSize) }
        inFlight[key] = task
        do {
            let image = try await task.value
            inFlight[key] = nil
            cache.setObject(image, forKey: cacheKey)
            return image
        } catch {
            inFlight[key] = nil
            throw error
        }
    }

    func diskUsage() -> (files: Int, bytes: Int64) {
        let files = artworkFiles()
        return (files.count, files.reduce(0) { $0 + $1.bytes })
    }

    func clearDisk() -> (files: Int, bytes: Int64, failures: [String]) {
        cache.removeAllObjects()
        var total = 0
        var bytes: Int64 = 0
        var failures: [String] = []
        for file in artworkFiles() {
            do {
                try FileManager.default.removeItem(at: file.url)
                total += 1
                bytes += file.bytes
            } catch {
                failures.append(error.localizedDescription)
            }
        }
        if total > 0 { NotificationCenter.default.post(name: Self.diskCacheDidChange, object: self) }
        return (total, bytes, failures)
    }

    private func artworkFiles() -> [(url: URL, bytes: Int64)] {
        guard let root = diskCache?.rootURL else { return [] }
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: root, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey]
        )) ?? []
        return urls.compactMap { url in
            guard url.pathExtension == "img",
                  let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
                  values.isRegularFile == true else { return nil }
            return (url, Int64(values.fileSize ?? 0))
        }
    }

    private func load(url: URL, maxPixelSize: Int) async throws -> CGImage {
        if let diskCache, let data = diskCache.data(for: url) {
            if let image = try? Self.downsample(data: data, maxPixelSize: maxPixelSize) {
                return image
            }
            diskCache.remove(for: url)
        }
        let (data, response) = try await session.data(from: url)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw LoaderError.httpStatus(http.statusCode)
        }
        let image = try Self.downsample(data: data, maxPixelSize: maxPixelSize)
        if let diskCache, (try? diskCache.store(data, for: url)) != nil {
            NotificationCenter.default.post(name: Self.diskCacheDidChange, object: self)
        }
        return image
    }

    private nonisolated static func downsample(data: Data, maxPixelSize: Int) throws -> CGImage {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            throw LoaderError.decodingFailed
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw LoaderError.decodingFailed
        }
        return image
    }
}