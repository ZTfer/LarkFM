import AVFoundation
import Foundation
import LarkFMCore

/// AVPlayer-backed engine with rate control (M3).
@MainActor
public final class AVPlayerEngine: PlaybackEngine {
    public var boundSessionID: PlaybackSessionID?
    public var onPositionMs: ((Int, PlaybackSessionID) -> Void)?
    public var onStatus: ((PlaybackStatus, PlaybackSessionID) -> Void)?
    public var onEnded: ((PlaybackSessionID) -> Void)?

    private let player = AVPlayer()
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var itemStatusObservation: NSKeyValueObservation?
    private var timeControlObservation: NSKeyValueObservation?
    private var failureObserver: NSObjectProtocol?
    private var wantsToPlay = false
    private var hasFailed = false
    private var desiredRate: Float = 1

    public init() {
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        try? AVAudioSession.sharedInstance().setActive(true)
        #endif
    }

    public func load(url: URL, sessionID: PlaybackSessionID) async throws {
        stop()
        boundSessionID = sessionID
        hasFailed = false
        onStatus?(.loading, sessionID)

        let item = AVPlayerItem(url: url)
        player.replaceCurrentItem(with: item)
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.5, preferredTimescale: 600),
            queue: .main
        ) { [weak self] time in
            Task { @MainActor in
                guard let self, self.boundSessionID == sessionID, self.player.currentItem === item,
                      time.seconds.isFinite else { return }
                self.onPositionMs?(max(0, Int(time.seconds * 1000)), sessionID)
            }
        }
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.boundSessionID == sessionID, self.player.currentItem === item else { return }
                self.onEnded?(sessionID)
            }
        }
        failureObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] notification in
            let message = (notification.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error)?
                .localizedDescription ?? "Playback failed"
            Task { @MainActor in
                guard let self, self.boundSessionID == sessionID, self.player.currentItem === item else { return }
                self.fail(message, sessionID: sessionID)
            }
        }
        itemStatusObservation = item.observe(\.status, options: [.new]) { [weak self] observedItem, _ in
            Task { @MainActor in
                guard let self, self.boundSessionID == sessionID, self.player.currentItem === observedItem,
                      observedItem.status == .failed else { return }
                self.fail(observedItem.error?.localizedDescription ?? "Playback failed", sessionID: sessionID)
            }
        }
        timeControlObservation = player.observe(\.timeControlStatus, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in
                guard let self, self.boundSessionID == sessionID, self.player.currentItem === item else { return }
                self.publishTransportStatus()
            }
        }

        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(5)
        while true {
            try Task.checkCancellation()
            if item.status == .readyToPlay { return }
            if item.status == .failed { throw item.error ?? PlaybackEngineError.loadFailed }
            guard clock.now < deadline else { throw PlaybackEngineError.loadTimedOut }
            try await Task.sleep(for: .milliseconds(100))
        }
    }

    public func play() {
        guard player.currentItem?.status == .readyToPlay, !hasFailed else { return }
        wantsToPlay = true
        player.play()
        player.rate = desiredRate
        publishTransportStatus()
    }

    public func pause() {
        wantsToPlay = false
        player.pause()
        publishTransportStatus()
    }

    public func seek(toMs positionMs: Int) async -> Bool {
        guard player.currentItem?.status == .readyToPlay else { return false }
        let time = CMTime(seconds: Double(positionMs) / 1000, preferredTimescale: 600)
        return await player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
    }

    public func stop() {
        boundSessionID = nil
        wantsToPlay = false
        clearItemObservers()
        player.pause()
        player.replaceCurrentItem(with: nil)
    }

    private func publishTransportStatus() {
        guard let session = boundSessionID, player.currentItem?.status == .readyToPlay, !hasFailed else { return }
        let status: PlaybackStatus = wantsToPlay
            ? (player.timeControlStatus == .playing ? .playing : .buffering)
            : .paused
        onStatus?(status, session)
    }

    private func fail(_ message: String, sessionID: PlaybackSessionID) {
        hasFailed = true
        player.pause()
        onStatus?(.failed(message: message), sessionID)
    }

    public func setRate(_ rate: Float) {
        desiredRate = rate
        if player.timeControlStatus == .playing || player.rate > 0 {
            player.rate = rate
        }
    }

    public func setVolume(_ volume: Float) {
        player.volume = volume
    }

    public func currentPositionMs() -> Int {
        let seconds = player.currentTime().seconds
        guard seconds.isFinite else { return 0 }
        return max(0, Int(seconds * 1000))
    }

    public func currentDurationMs() -> Int? {
        guard let duration = player.currentItem?.duration.seconds, duration.isFinite, duration > 0 else {
            return nil
        }
        return Int(duration * 1000)
    }

    public func currentRate() -> Float { desiredRate }

    private func clearItemObservers() {
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
            self.endObserver = nil
        }
        if let timeObserver {
            player.removeTimeObserver(timeObserver)
            self.timeObserver = nil
        }
        if let failureObserver {
            NotificationCenter.default.removeObserver(failureObserver)
            self.failureObserver = nil
        }
        timeControlObservation?.invalidate()
        timeControlObservation = nil
        itemStatusObservation?.invalidate()
        itemStatusObservation = nil
    }
}

public enum PlaybackEngineError: LocalizedError, Sendable {
    case loadFailed
    case loadTimedOut
    case seekFailed
    case downloadMissing

    public var errorDescription: String? {
        switch self {
        case .loadFailed: "Playback failed"
        case .loadTimedOut: "Audio took too long to load."
        case .seekFailed: "Could not restore the playback position."
        case .downloadMissing: "The downloaded audio is missing."
        }
    }
}
