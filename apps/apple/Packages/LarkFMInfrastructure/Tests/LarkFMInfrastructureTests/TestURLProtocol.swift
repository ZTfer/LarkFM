import Foundation

/// Records requests and serves canned responses for Auth / Sync / FeedFetcher tests.
/// Suites that use this type must be `@Suite(.serialized)` and call `reset()` at the start of each test.
final class TestURLProtocol: URLProtocol, @unchecked Sendable {
    struct Stub: Sendable {
        var statusCode: Int
        var headers: [String: String]
        var body: Data
        var error: (any Error)?
        var stall = false

        static func json(_ status: Int, object: Any, headers: [String: String] = [:]) throws -> Stub {
            let data = try JSONSerialization.data(withJSONObject: object)
            var h = headers
            h["Content-Type"] = "application/json"
            return Stub(statusCode: status, headers: h, body: data, error: nil)
        }

        static func data(_ status: Int, body: Data, headers: [String: String] = [:]) -> Stub {
            Stub(statusCode: status, headers: headers, body: body, error: nil)
        }
    }

    enum ProtocolError: Error {
        case noStubEnqueued
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var stubs: [Stub] = []
    nonisolated(unsafe) private static var recorded: [URLRequest] = []
    nonisolated(unsafe) private static var stopped = 0

    static func reset() {
        lock.lock()
        stubs = []
        recorded = []
        stopped = 0
        lock.unlock()
    }

    static func enqueue(_ stub: Stub) {
        lock.lock()
        stubs.append(stub)
        lock.unlock()
    }

    static func recordedRequests() -> [URLRequest] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    static func stopCount() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return stopped
    }

    override class func canInit(with request: URLRequest) -> Bool { true }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        var recordedRequest = request
        if recordedRequest.httpBody == nil, let streamed = Self.readBodyStream(request) {
            recordedRequest.httpBody = streamed
        }
        Self.lock.lock()
        Self.recorded.append(recordedRequest)
        let stub = Self.stubs.isEmpty ? nil : Self.stubs.removeFirst()
        Self.lock.unlock()

        guard let stub else {
            client?.urlProtocol(self, didFailWithError: ProtocolError.noStubEnqueued)
            return
        }
        if stub.stall { return }
        if let error = stub.error {
            client?.urlProtocol(self, didFailWithError: error)
            return
        }
        let response = HTTPURLResponse(
            url: request.url ?? URL(string: "https://example.invalid")!,
            statusCode: stub.statusCode,
            httpVersion: "HTTP/1.1",
            headerFields: stub.headers
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: stub.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {
        Self.lock.lock()
        Self.stopped += 1
        Self.lock.unlock()
    }

    private static func readBodyStream(_ request: URLRequest) -> Data? {
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 1024)
        defer { buffer.deallocate() }
        while stream.hasBytesAvailable {
            let count = stream.read(buffer, maxLength: 1024)
            if count <= 0 { break }
            data.append(buffer, count: count)
        }
        return data
    }

    static func makeSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [TestURLProtocol.self]
        config.httpShouldSetCookies = false
        return URLSession(configuration: config)
    }
}
