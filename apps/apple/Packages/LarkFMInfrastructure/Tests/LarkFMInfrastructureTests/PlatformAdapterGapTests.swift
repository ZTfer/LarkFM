import AVFoundation
import Foundation
import MediaPlayer
import os
import Testing
@testable import LarkFMCore
@testable import LarkFMInfrastructure

func silentWAV(sampleCount: Int = 1_600) -> Data {
    let sampleRate: UInt32 = 8_000
    let dataSize = UInt32(sampleCount * 2)
    var data = Data()
    func append(_ text: String) { data.append(contentsOf: text.utf8) }
    func append32(_ value: UInt32) {
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }
    func append16(_ value: UInt16) {
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }
    append("RIFF")
    append32(36 + dataSize)
    append("WAVE")
    append("fmt ")
    append32(16)
    append16(1)
    append16(1)
    append32(sampleRate)
    append32(sampleRate * 2)
    append16(2)
    append16(16)
    append("data")
    append32(dataSize)
    data.append(Data(count: Int(dataSize)))
    return data
}

@Test(.enabled(
    if: ProcessInfo.processInfo.environment["LARKFM_RUN_KEYCHAIN_TESTS"] == "1",
    "Requires access to the macOS login Keychain"
))
func keychainSessionStoreRoundTripsAndClears() throws {
    let store = KeychainSessionStore(
        service: "studio.mellowbit.larkfm.tests.\(UUID().uuidString)",
        account: "session"
    )
    defer { try? store.clear() }
    #expect(try store.load() == nil)
    let session = AuthSession(
        userID: "kc-user",
        email: "kc@test.com",
        accessToken: "access",
        refreshToken: "refresh"
    )
    try store.save(session)
    let loaded = try store.load()
    #expect(loaded?.userID == "kc-user")
    #expect(loaded?.accessToken == "access")
    #expect(loaded?.refreshToken == "refresh")
    try store.clear()
    #expect(try store.load() == nil)
}

private final class CancelProbeProtocol: URLProtocol, @unchecked Sendable {
    static let stopped = OSAllocatedUnfairLock(initialState: false)

    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.scheme == "larkfm-cancel"
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {}

    override func stopLoading() {
        Self.stopped.withLock { $0 = true }
        client?.urlProtocol(self, didFailWithError: URLError(.cancelled))
    }
}

@Test func urlSessionDownloadTransportCancelStopsTheTask() async throws {
    CancelProbeProtocol.stopped.withLock { $0 = false }
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [CancelProbeProtocol.self]
    let transport = URLSessionDownloadTransport(configuration: configuration)
    let destination = FileManager.default.temporaryDirectory
        .appendingPathComponent("larkfm-cancel-\(UUID().uuidString).bin")
    defer { try? FileManager.default.removeItem(at: destination) }

    let work = Task {
        try await transport.download(
            from: URL(string: "larkfm-cancel://hold")!,
            destination: destination,
            resumeData: nil
        ) { _ in }
    }
    try await Task.sleep(nanoseconds: 100_000_000)
    work.cancel()
    let outcome = await work.result
    guard case .failure(let error) = outcome else {
        Issue.record("expected cancellation")
        return
    }
    #expect(error is CancellationError || (error as? DownloadTransportError) == .cancelled)
    let stopped = CancelProbeProtocol.stopped.withLock { $0 }
    #expect(stopped)
}

private final class MissingDownloadProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.host == "missing-download.example.test"
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url,
              let response = HTTPURLResponse(url: url, statusCode: 404, httpVersion: nil, headerFields: nil) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data("Not found".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@Test func urlSessionDownloadRejectsHTTPErrorBody() async throws {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [MissingDownloadProtocol.self]
    let transport = URLSessionDownloadTransport(configuration: configuration)
    let destination = FileManager.default.temporaryDirectory
        .appendingPathComponent("larkfm-http-error-\(UUID().uuidString).partial")
    defer { try? FileManager.default.removeItem(at: destination) }

    await #expect(throws: DownloadTransportError.network("HTTP 404")) {
        try await transport.download(
            from: URL(string: "https://missing-download.example.test/audio.mp3")!,
            destination: destination,
            resumeData: nil
        ) { _ in }
    }
    #expect(!FileManager.default.fileExists(atPath: destination.path))
}

@Test func urlSessionDownloadTransportCopiesFileAndRejectsBadResumeData() async throws {
    let source = FileManager.default.temporaryDirectory
        .appendingPathComponent("larkfm-src-\(UUID().uuidString).bin")
    let destination = FileManager.default.temporaryDirectory
        .appendingPathComponent("larkfm-dst-\(UUID().uuidString).bin")
    defer {
        try? FileManager.default.removeItem(at: source)
        try? FileManager.default.removeItem(at: destination)
    }
    let payload = Data("downloaded-bytes".utf8)
    try payload.write(to: source)

    let transport = URLSessionDownloadTransport()
    let progress = OSAllocatedUnfairLock(initialState: false)
    let result = try await transport.download(
        from: source,
        destination: destination,
        resumeData: nil
    ) { fraction in
        if fraction >= 1 {
            progress.withLock { $0 = true }
        }
    }
    #expect(result.temporaryFileURL == destination)
    #expect(try Data(contentsOf: destination) == payload)
    #expect(progress.withLock { $0 })

    let refusedDestination = FileManager.default.temporaryDirectory
        .appendingPathComponent("larkfm-refused-\(UUID().uuidString).bin")
    defer { try? FileManager.default.removeItem(at: refusedDestination) }
    do {
        _ = try await transport.download(
            from: URL(string: "http://127.0.0.1:1/larkfm-refused")!,
            destination: refusedDestination,
            resumeData: nil
        ) { _ in }
        Issue.record("expected a network error")
    } catch let error as DownloadTransportError {
        if case .network = error {
            // connection refused
        } else {
            Issue.record("unexpected \(error)")
        }
    }
}

@Test @MainActor
func avPlayerEngineLoadsLocalWavAndStops() async throws {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("larkfm-\(UUID().uuidString).wav")
    try silentWAV().write(to: url)
    defer { try? FileManager.default.removeItem(at: url) }

    let engine = AVPlayerEngine()
    let session = PlaybackSessionID()
    var statuses: [PlaybackStatus] = []
    engine.onStatus = { status, bound in
        if bound == session { statuses.append(status) }
    }
    try await engine.load(url: url, sessionID: session)
    #expect(engine.boundSessionID == session)
    #expect(engine.currentDurationMs() != nil)
    engine.setRate(1.25)
    #expect(engine.currentRate() == 1.25)
    engine.play()
    engine.pause()
    await engine.seek(toMs: 40)
    #expect(engine.currentPositionMs() >= 0)
    #expect(statuses.contains { if case .loading = $0 { return true }; return false })
    engine.stop()
    #expect(engine.boundSessionID == nil)

    let missing = FileManager.default.temporaryDirectory
        .appendingPathComponent("larkfm-missing-\(UUID().uuidString).wav")
    await #expect(throws: Error.self) {
        try await engine.load(url: missing, sessionID: PlaybackSessionID())
    }
}

@Test @MainActor
func nowPlayingBridgePublishesAndClears() async throws {
    let engine = FakePlaybackEngine()
    let controller = PlaybackController(
        engine: engine,
        stateRepository: InMemoryEpisodeStateRepository()
    )
    let bridge = NowPlayingBridge()
    bridge.publish()
    #expect(MPNowPlayingInfoCenter.default().nowPlayingInfo == nil)

    let identity = EpisodePlaybackIdentity(
        feedKey: try FeedKey.fromRawURLString("https://example.com/np.xml"),
        episodeKey: EpisodeKey(rawValue: "np", source: .guid),
        title: "Now Playing Title",
        enclosureURL: URL(string: "https://cdn.example.com/np.mp3")!,
        durationMs: 60_000
    )
    controller.play(identity)
    await controller.waitForPendingCommands()
    bridge.attach(playback: controller)
    let info = MPNowPlayingInfoCenter.default().nowPlayingInfo
    #expect(info?[MPMediaItemPropertyTitle] as? String == "Now Playing Title")
    #expect(info?[MPMediaItemPropertyPlaybackDuration] as? Double == 60)

    bridge.attach(playback: controller)
    controller.stopAndClear()
    await controller.waitForPendingCommands()
    bridge.publish()
    #expect(MPNowPlayingInfoCenter.default().nowPlayingInfo == nil)
}

@Test func inMemorySyncStoreRoundTripsMapsAndTombstones() async throws {
    let store = InMemorySyncStore()
    let feed = try FeedKey.fromRawURLString("https://example.com/mem.xml")
    let episode = EpisodeKey(rawValue: "ep", source: .guid)
    try await store.upsertPodcastMap(
        CloudPodcastMap(
            feedKey: feed,
            cloudPodcastID: "pod",
            feedURL: "https://example.com/mem.xml",
            itunesID: "it-1"
        )
    )
    #expect(try await store.fetchPodcastMap(feedKey: feed)?.cloudPodcastID == "pod")
    #expect(try await store.fetchPodcastMap(cloudID: "pod")?.itunesID == "it-1")
    #expect(try await store.fetchPodcastMap(itunesID: "it-1")?.cloudPodcastID == "pod")

    let map = CloudEpisodeMap(
        feedKey: feed,
        episodeKey: episode,
        cloudEpisodeID: "epc",
        cloudPodcastID: "pod"
    )
    try await store.upsertEpisodeMap(map)
    #expect(try await store.fetchEpisodeMap(compositeKey: map.compositeKey)?.cloudEpisodeID == "epc")
    #expect(try await store.fetchEpisodeMap(cloudID: "epc")?.feedKey == feed)

    try await store.recordTombstone(kind: .favorite, cloudID: "epc", userID: "u")
    try await store.recordTombstone(kind: .favorite, cloudID: "epc", userID: "u")
    #expect(try await store.pendingTombstones(kind: .favorite, userID: "u") == ["epc"])
    try await store.resolveTombstones(kind: .favorite, userID: "u", cloudIDs: ["epc"])
    #expect(try await store.pendingTombstones(kind: .favorite, userID: "u").isEmpty)

    try await store.recordTombstone(kind: .queue, cloudID: "q", userID: "u")
    try await store.clearTombstones(userID: "u")
    #expect(try await store.pendingTombstones(kind: .queue, userID: "u").isEmpty)

    try await store.setMeta(userID: "u", key: "k", value: "v")
    #expect(try await store.getMeta(userID: "u", key: "k") == "v")
    try await store.clearMeta(userID: "u")
    #expect(try await store.getMeta(userID: "u", key: "k") == nil)
}
