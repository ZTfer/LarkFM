import Foundation
import LarkFMCore
import MediaPlayer

/// Bridges PlaybackController to system Now Playing / remote commands (macOS + iOS).
@MainActor
public final class NowPlayingBridge {
    private weak var playback: PlaybackController?
    private var configured = false

    public init() {}

    public func attach(playback: PlaybackController) {
        self.playback = playback
        guard !configured else {
            publish()
            return
        }
        configured = true
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.playback?.resume() }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.playback?.pause() }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.playback?.togglePlayPause() }
            return .success
        }
        center.skipForwardCommand.isEnabled = true
        center.skipForwardCommand.preferredIntervals = [NSNumber(value: PlaybackSettings.skipForwardSeconds())]
        center.skipForwardCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.playback?.skipForward() }
            return .success
        }
        center.skipBackwardCommand.isEnabled = true
        center.skipBackwardCommand.preferredIntervals = [NSNumber(value: PlaybackSettings.skipBackSeconds())]
        center.skipBackwardCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.playback?.skipBackward() }
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else {
                return .commandFailed
            }
            let ms = Int(event.positionTime * 1000)
            Task { @MainActor in self?.playback?.seek(toMs: ms) }
            return .success
        }
        publish()
    }

    public func publish() {
        guard let playback else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        guard let current = playback.current else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: current.title,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: Double(playback.positionMs) / 1000.0,
            MPNowPlayingInfoPropertyPlaybackRate: playback.status == .playing ? playback.rate : 0.0,
        ]
        if let duration = playback.durationMs {
            info[MPMediaItemPropertyPlaybackDuration] = Double(duration) / 1000.0
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}
