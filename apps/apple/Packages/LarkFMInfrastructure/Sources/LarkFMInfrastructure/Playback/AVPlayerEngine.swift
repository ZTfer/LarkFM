import AVFoundation
import Foundation
import LarkFMCore

/// AVPlayer-backed engine. E1: foreground playback only; full audio session / Now Playing is M3.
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

    public init() {
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.5, preferredTimescale: 600),
            queue: .main
        ) { [weak self] time in
            Task { @MainActor in
                guard let self, let session = self.boundSessionID else { return }
                let ms = Int(time.seconds * 1000)
                self.onPositionMs?(max(0, ms), session)
            }
        }
    }

    public func load(url: URL, sessionID: PlaybackSessionID) async throws {
        boundSessionID = sessionID
        onStatus?(.loading, sessionID)

        clearItemObservers()
        let item = AVPlayerItem(url: url)
        player.replaceCurrentItem(with: item)

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, let session = self.boundSessionID else { return }
                self.onEnded?(session)
            }
        }

        itemStatusObservation = item.observe(\.status, options: [.new]) { [weak self] observedItem, _ in
            Task { @MainActor in
                guard let self, let session = self.boundSessionID else { return }
                switch observedItem.status {
                case .readyToPlay:
                    self.onStatus?(.paused, session)
                case .failed:
                    let message = observedItem.error?.localizedDescription ?? "Playback failed"
                    self.onStatus?(.failed(message: message), session)
                default:
                    break
                }
            }
        }

        for _ in 0..<50 {
            if item.status == .readyToPlay { return }
            if item.status == .failed {
                throw item.error ?? PlaybackEngineError.loadFailed
            }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
    }

    public func play() {
        player.play()
        if let session = boundSessionID {
            onStatus?(.playing, session)
        }
    }

    public func pause() {
        player.pause()
        if let session = boundSessionID {
            onStatus?(.paused, session)
        }
    }

    public func seek(toMs positionMs: Int) async {
        let seconds = Double(positionMs) / 1000.0
        let time = CMTime(seconds: seconds, preferredTimescale: 600)
        await player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
    }

    public func stop() {
        player.pause()
        player.replaceCurrentItem(with: nil)
        clearItemObservers()
        boundSessionID = nil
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

    private func clearItemObservers() {
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
            self.endObserver = nil
        }
        itemStatusObservation?.invalidate()
        itemStatusObservation = nil
    }
}

public enum PlaybackEngineError: Error, Sendable {
    case loadFailed
}
