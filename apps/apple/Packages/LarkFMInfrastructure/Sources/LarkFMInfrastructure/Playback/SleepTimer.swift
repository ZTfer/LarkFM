import Foundation
import LarkFMCore
import Observation

@MainActor
@Observable
public final class SleepTimer {
    public private(set) var state: SleepTimerState = .inactive
    /// Set when timer fires; consumed by playback continuous-play gate.
    public private(set) var firedBlockingNext = false

    private var pollTask: Task<Void, Never>?
    private var onFire: (@MainActor () -> Void)?

    public init() {}

    public func configure(onFire: @escaping @MainActor () -> Void) {
        self.onFire = onFire
    }

    public func setMode(_ mode: SleepTimerMode, referenceNow: Date = Date()) {
        firedBlockingNext = false
        switch mode {
        case .off:
            cancel(keepPlayback: true)
        case .minutes(let minutes):
            state = SleepTimerState(
                mode: mode,
                firesAt: referenceNow.addingTimeInterval(TimeInterval(minutes * 60))
            )
            startPolling()
        case .endOfEpisode:
            state = SleepTimerState(mode: .endOfEpisode, firesAt: nil)
            stopPolling()
        }
    }

    public func cancel(keepPlayback: Bool) {
        state = .inactive
        stopPolling()
        // keepPlayback: cancel must not pause — caller decides.
        _ = keepPlayback
    }

    /// Call when current episode ends naturally.
    public func handleEpisodeEnded() -> Bool {
        guard case .endOfEpisode = state.mode else { return false }
        fire()
        return true
    }

    public func clearFiredFlag() {
        firedBlockingNext = false
    }

    private func fire() {
        firedBlockingNext = true
        state = .inactive
        stopPolling()
        onFire?()
    }

    private func startPolling() {
        stopPolling()
        pollTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard let self else { return }
                if let firesAt = self.state.firesAt, Date() >= firesAt {
                    self.fire()
                    return
                }
            }
        }
    }

    private func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
    }
}
