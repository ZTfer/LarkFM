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

    private let defaults: UserDefaults?
    private static let defaultsKey = "larkfm.sleepTimer"

    public init(defaults: UserDefaults? = nil) {
        self.defaults = defaults
    }

    public func restore(now: Date = Date()) {
        guard let data = defaults?.data(forKey: Self.defaultsKey),
              let saved = try? JSONDecoder().decode(SleepTimerState.self, from: data) else { return }
        if let deadline = saved.firesAt, deadline <= now {
            cancel(keepPlayback: true)
            return
        }
        state = saved
        if saved.firesAt != nil { startPolling() }
    }

    public func hasBlockedAdvance(now: Date = Date()) -> Bool {
        if let deadline = state.firesAt, deadline <= now { fire() }
        return firedBlockingNext
    }

    private func persist() {
        if state.mode == .off {
            defaults?.removeObject(forKey: Self.defaultsKey)
        } else {
            defaults?.set(try? JSONEncoder().encode(state), forKey: Self.defaultsKey)
        }
    }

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
        persist()
    }

    public func cancel(keepPlayback: Bool) {
        state = .inactive
        firedBlockingNext = false
        stopPolling()
        persist()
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
        persist()
        onFire?()
    }

    private func startPolling() {
        stopPolling()
        pollTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard !Task.isCancelled, let self else { return }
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
