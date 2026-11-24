import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import LarkFMInfrastructure

/// Dedicated stub so this suite never shares TestURLProtocol's global queue with parallel suites.
private final class ArtworkTestURLProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var stubs: [(status: Int, body: Data)] = []
    nonisolated(unsafe) private static var recorded: [URLRequest] = []

    static func reset() {
        lock.lock()
        stubs = []
        recorded = []
        lock.unlock()
    }

    static func enqueue(status: Int, body: Data) {
        lock.lock()
        stubs.append((status, body))
        lock.unlock()
    }

    static func recordedCount() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return recorded.count
    }

    static func makeSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ArtworkTestURLProtocol.self]
        config.httpShouldSetCookies = false
        return URLSession(configuration: config)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lock.lock()
        Self.recorded.append(request)
        let stub = Self.stubs.isEmpty ? nil : Self.stubs.removeFirst()
        Self.lock.unlock()

        guard let stub else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        let response = HTTPURLResponse(
            url: request.url ?? URL(string: "https://example.invalid")!,
            statusCode: stub.status,
            httpVersion: "HTTP/1.1",
            headerFields: [:]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: stub.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@Suite(.serialized)
struct ArtworkImageLoaderTests {
    private func makePNGData(pixels: Int) throws -> Data {
        let context = try #require(CGContext(
            data: nil,
            width: pixels,
            height: pixels,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: pixels, height: pixels))
        let image = try #require(context.makeImage())
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(
            data, UTType.png.identifier as CFString, 1, nil
        ))
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
        return data as Data
    }

    @Test func downsamplesToTargetPixels() async throws {
        ArtworkTestURLProtocol.reset()
        let url = URL(string: "https://example.com/art.png")!
        ArtworkTestURLProtocol.enqueue(status: 200, body: try makePNGData(pixels: 512))
        let loader = ArtworkImageLoader(session: ArtworkTestURLProtocol.makeSession())

        let image = try await loader.image(for: url, maxPixelSize: 64)

        #expect(image.width <= 64)
        #expect(image.height <= 64)
    }

    @Test func secondCallHitsMemoryCache() async throws {
        ArtworkTestURLProtocol.reset()
        let url = URL(string: "https://example.com/cached.png")!
        ArtworkTestURLProtocol.enqueue(status: 200, body: try makePNGData(pixels: 256))
        let loader = ArtworkImageLoader(session: ArtworkTestURLProtocol.makeSession())

        let first = try await loader.image(for: url, maxPixelSize: 44)
        let second = try await loader.image(for: url, maxPixelSize: 44)

        #expect(first.width == second.width)
        #expect(ArtworkTestURLProtocol.recordedCount() == 1)
    }

    @Test func differentSizesLoadSeparately() async throws {
        ArtworkTestURLProtocol.reset()
        let url = URL(string: "https://example.com/sizes.png")!
        ArtworkTestURLProtocol.enqueue(status: 200, body: try makePNGData(pixels: 512))
        ArtworkTestURLProtocol.enqueue(status: 200, body: try makePNGData(pixels: 512))
        let loader = ArtworkImageLoader(session: ArtworkTestURLProtocol.makeSession())

        let small = try await loader.image(for: url, maxPixelSize: 32)
        let large = try await loader.image(for: url, maxPixelSize: 128)

        #expect(small.width <= 32)
        #expect(large.width > 32)
        #expect(large.width <= 128)
        #expect(ArtworkTestURLProtocol.recordedCount() == 2)
    }

    @Test func httpFailureThrows() async throws {
        ArtworkTestURLProtocol.reset()
        let url = URL(string: "https://example.com/missing.png")!
        ArtworkTestURLProtocol.enqueue(status: 404, body: Data())
        let loader = ArtworkImageLoader(session: ArtworkTestURLProtocol.makeSession())

        await #expect(throws: (any Error).self) {
            _ = try await loader.image(for: url, maxPixelSize: 44)
        }
    }

    @Test func undecodableDataThrows() async throws {
        ArtworkTestURLProtocol.reset()
        let url = URL(string: "https://example.com/garbage.png")!
        ArtworkTestURLProtocol.enqueue(status: 200, body: Data("not an image".utf8))
        let loader = ArtworkImageLoader(session: ArtworkTestURLProtocol.makeSession())

        await #expect(throws: (any Error).self) {
            _ = try await loader.image(for: url, maxPixelSize: 44)
        }
    }
}