import CoreGraphics
import Foundation
import ImageIO

/// Serves downsampled artwork thumbnails so list scrolling never decodes full-size images on the main thread.
public actor ArtworkImageLoader {
    public static let shared = ArtworkImageLoader()

    public enum LoaderError: Error {
        case httpStatus(Int)
        case decodingFailed
    }

    private let session: URLSession
    private let cache = NSCache<NSString, CGImage>()
    private var inFlight: [String: Task<CGImage, any Error>] = [:]

    public init(session: URLSession = .shared) {
        self.session = session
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

    private func load(url: URL, maxPixelSize: Int) async throws -> CGImage {
        let (data, response) = try await session.data(from: url)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw LoaderError.httpStatus(http.statusCode)
        }
        return try Self.downsample(data: data, maxPixelSize: maxPixelSize)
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