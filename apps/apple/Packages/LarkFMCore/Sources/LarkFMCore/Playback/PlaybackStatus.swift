import Foundation

public enum PlaybackStatus: Hashable, Sendable, Codable {
    case idle
    case loading
    case buffering
    case playing
    case paused
    case ended
    case failed(message: String)
}

public enum PlaybackCommand: Sendable {
    case play(EpisodePlaybackIdentity)
    case pause
    case resume
    case seek(positionMs: Int)
    case stop
}
