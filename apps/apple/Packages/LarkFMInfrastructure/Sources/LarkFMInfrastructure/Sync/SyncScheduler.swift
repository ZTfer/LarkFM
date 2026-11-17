import Foundation
import LarkFMCore

/// Login immediate sync, 5-minute periodic, 10s playback debounce.
@MainActor
public final class SyncScheduler {
    public private(set) var lastResult: SyncResult?
    public var onDone: ((SyncResult) -> Void)?

    private let engine: SyncEngine
    private var periodicTask: Task<Void, Never>?
    private var debounceTask: Task<Void, Never>?

    public init(engine: SyncEngine) {
        self.engine = engine
    }

    public func startPeriodic() {
        stopPeriodic()
        periodicTask = Task { [weak self] in
            guard let self else { return }
            let first = await self.engine.sync()
            await MainActor.run {
                self.lastResult = first
                self.onDone?(first)
            }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5 * 60 * 1_000_000_000)
                guard !Task.isCancelled else { break }
                let result = await self.engine.sync()
                await MainActor.run {
                    self.lastResult = result
                    self.onDone?(result)
                }
            }
        }
    }

    public func stopPeriodic() {
        periodicTask?.cancel()
        periodicTask = nil
        debounceTask?.cancel()
        debounceTask = nil
    }

    @discardableResult
    public func syncNow() async -> SyncResult {
        let result = await engine.sync()
        lastResult = result
        onDone?(result)
        return result
    }

    public func requestSync() {
        debounceTask?.cancel()
        debounceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 10 * 1_000_000_000)
            guard !Task.isCancelled, let self else { return }
            _ = await self.syncNow()
        }
    }
}
