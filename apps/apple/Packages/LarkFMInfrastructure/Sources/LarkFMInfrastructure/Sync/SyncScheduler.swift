import Foundation
import LarkFMCore

/// Login immediate sync, 5-minute periodic, 10s playback debounce.
@MainActor
public final class SyncScheduler {
    public static let defaultDebounceInterval: TimeInterval = 10
    public static let defaultPeriodicInterval: TimeInterval = 5 * 60

    public private(set) var lastResult: SyncResult?
    public var onDone: ((SyncResult) -> Void)?
    public private(set) var syncInvocationCount = 0

    private let engine: SyncEngine
    private let debounceInterval: TimeInterval
    private let periodicInterval: TimeInterval
    private var periodicTask: Task<Void, Never>?
    private var debounceTask: Task<Void, Never>?

    public init(
        engine: SyncEngine,
        debounceInterval: TimeInterval = SyncScheduler.defaultDebounceInterval,
        periodicInterval: TimeInterval = SyncScheduler.defaultPeriodicInterval
    ) {
        self.engine = engine
        self.debounceInterval = debounceInterval
        self.periodicInterval = periodicInterval
    }

    public func startPeriodic() {
        stopPeriodic()
        periodicTask = Task { [weak self] in
            guard let self else { return }
            let first = await self.engine.sync()
            await MainActor.run {
                self.syncInvocationCount &+= 1
                self.lastResult = first
                self.onDone?(first)
            }
            while !Task.isCancelled {
                let nanos = UInt64(max(self.periodicInterval, 0) * 1_000_000_000)
                try? await Task.sleep(nanoseconds: nanos)
                guard !Task.isCancelled else { break }
                let result = await self.engine.sync()
                await MainActor.run {
                    self.syncInvocationCount &+= 1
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
        syncInvocationCount &+= 1
        lastResult = result
        onDone?(result)
        return result
    }

    public func requestSync() {
        debounceTask?.cancel()
        debounceTask = Task { [weak self] in
            guard let self else { return }
            let nanos = UInt64(max(self.debounceInterval, 0) * 1_000_000_000)
            try? await Task.sleep(nanoseconds: nanos)
            guard !Task.isCancelled else { return }
            _ = await self.syncNow()
        }
    }
}
