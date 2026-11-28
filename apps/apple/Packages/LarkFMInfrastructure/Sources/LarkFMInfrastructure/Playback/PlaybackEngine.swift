import Foundation
import LarkFMCore

@MainActor
public protocol PlaybackEngine: AnyObject {
    var boundSessionID: PlaybackSessionID? { get set }
    var onPositionMs: ((Int, PlaybackSessionID) -> Void)? { get set }
    var onStatus: ((PlaybackStatus, PlaybackSessionID) -> Void)? { get set }
    var onEnded: ((PlaybackSessionID) -> Void)? { get set }

    func load(url: URL, sessionID: PlaybackSessionID) async throws
    func play()
    func pause()
    func seek(toMs positionMs: Int) async -> Bool
    func stop()
    func setRate(_ rate: Float)
    func setVolume(_ volume: Float)
    func currentPositionMs() -> Int
    func currentDurationMs() -> Int?
    func currentRate() -> Float
}

public extension PlaybackEngine {
    func setVolume(_ volume: Float) {}
}
