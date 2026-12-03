import Foundation
import LarkFMCore
import Network
import Observation

struct RefreshNetworkPath: Equatable, Sendable {
    var available: Bool
    var expensive = false
    var constrained = false

    func allowsScheduledRefresh(pauseOnRestrictedNetwork: Bool) -> Bool {
        available && (!pauseOnRestrictedNetwork || (!expensive && !constrained))
    }
}

@MainActor
@Observable
public final class FeedRefreshCoordinator {
    public private(set) var isRefreshingAll = false
    public private(set) var lastGlobalError: String?
    public private(set) var lastManualOutcomes: [FeedRefreshOutcome]?
    private var backgroundEnabled = RefreshSettings.backgroundEnabled()
    private var isSuspended = false
    private var pauseOnRestrictedNetwork: Bool
    private var networkPath: RefreshNetworkPath?
    private var pathMonitor: NWPathMonitor?
    private var pathMonitorGeneration = 0
    private let observeNetwork: Bool
    public private(set) var perFeedPhase: [String: FeedRefreshPhase] = [:]

    private let fetcher: any FeedFetching
    private let repository: any FeedRefreshRepository
    private let metadataStore: FeedRefreshMetadataStore
    private let onLibraryChanged: @MainActor () -> Void
    private let onRefreshSucceeded: @MainActor (SubscriptionSnapshot, [EpisodeSnapshot]) -> Void
    private var interval: RefreshInterval
    private var generations: [String: UInt64] = [:]
    private var inFlight: [String: Task<FeedRefreshOutcome, Never>] = [:]
    private var timerTask: Task<Void, Never>?
    private let maxConcurrent: Int

    public init(
        fetcher: any FeedFetching = URLSessionFeedFetcher(),
        repository: any FeedRefreshRepository,
        metadataFileURL: URL? = nil,
        interval: RefreshInterval = RefreshSettings.load(),
        maxConcurrent: Int = 2,
        observeNetwork: Bool = false,
        pauseOnRestrictedNetwork: Bool = RefreshSettings.pauseOnRestrictedNetwork(),
        onLibraryChanged: @escaping @MainActor () -> Void = {},
        onRefreshSucceeded: @escaping @MainActor (SubscriptionSnapshot, [EpisodeSnapshot]) -> Void = { _, _ in }
    ) {
        self.fetcher = fetcher
        self.repository = repository
        metadataStore = FeedRefreshMetadataStore(fileURL: metadataFileURL)
        self.interval = interval
        self.maxConcurrent = max(1, maxConcurrent)
        self.observeNetwork = observeNetwork
        self.pauseOnRestrictedNetwork = pauseOnRestrictedNetwork
        networkPath = observeNetwork ? nil : RefreshNetworkPath(available: true)
        self.onLibraryChanged = onLibraryChanged
        self.onRefreshSucceeded = onRefreshSucceeded
    }

    public func setInterval(_ interval: RefreshInterval) {
        self.interval = interval
        RefreshSettings.save(interval)
        restartTimer()
    }

    public func setBackgroundEnabled(_ enabled: Bool) {
        backgroundEnabled = enabled
        RefreshSettings.setBackgroundEnabled(enabled)
        restartTimer()
    }

    public func setPauseOnRestrictedNetwork(_ enabled: Bool) {
        pauseOnRestrictedNetwork = enabled
        RefreshSettings.setPauseOnRestrictedNetwork(enabled)
    }

    public func suspend() async {
        let running = inFlight.values
        stop()
        for task in running { _ = await task.value }
    }

    func stop() {
        isSuspended = true
        stopNetworkMonitoring()
        stopTimer()
        for (key, task) in inFlight {
            generations[key, default: 0] += 1
            task.cancel()
        }
        inFlight.removeAll()
    }

    public func cancelAndWait(feedKey: FeedKey) async {
        let task = inFlight[feedKey.rawValue]
        invalidate(feedKey: feedKey)
        _ = await task?.value
    }

    func clearMetadata(for feedKey: FeedKey) {
        metadataStore.set(nil, for: feedKey)
    }

    public func start() {
        startNetworkMonitoring()
        restartTimer()
    }

    private func startNetworkMonitoring() {
        guard observeNetwork, pathMonitor == nil, !isSuspended else { return }
        let monitor = NWPathMonitor()
        pathMonitor = monitor
        pathMonitorGeneration &+= 1
        let generation = pathMonitorGeneration
        monitor.pathUpdateHandler = { [weak self] path in
            let snapshot = RefreshNetworkPath(
                available: path.status == .satisfied,
                expensive: path.isExpensive,
                constrained: path.isConstrained
            )
            Task { @MainActor [weak self] in
                guard let self, self.pathMonitorGeneration == generation else { return }
                await self.updateNetworkPath(snapshot)
            }
        }
        monitor.start(queue: DispatchQueue(label: "studio.mellowbit.larkfm.feed-network"))
    }

    public func stopNetworkMonitoring() {
        pathMonitorGeneration &+= 1
        pathMonitor?.cancel()
        pathMonitor = nil
    }

    func updateNetworkPath(_ path: RefreshNetworkPath) async {
        let wasAllowed = allowsScheduledRefresh
        networkPath = path
        if !wasAllowed && allowsScheduledRefresh {
            await refreshDueSubscriptions()
            if timerTask != nil { restartTimer() }
        }
    }

    private var allowsScheduledRefresh: Bool {
        networkPath?.allowsScheduledRefresh(pauseOnRestrictedNetwork: pauseOnRestrictedNetwork) == true
    }

    public func stopTimer() {
        timerTask?.cancel()
        timerTask = nil
    }

    /// Invalidate in-flight work for a feed (e.g. after cancel).
    public func invalidate(feedKey: FeedKey) {
        let key = feedKey.rawValue
        generations[key, default: 0] += 1
        inFlight[key]?.cancel()
        inFlight[key] = nil
        perFeedPhase[key] = .idle
    }

    @discardableResult
    public func refresh(feedKey: FeedKey) -> Task<FeedRefreshOutcome, Never> {
        refresh(feedKey: feedKey, scheduledAt: nil)
    }

    private func refresh(feedKey: FeedKey, scheduledAt: Date?) -> Task<FeedRefreshOutcome, Never> {
        let key = feedKey.rawValue
        if let existing = inFlight[key] {
            return existing
        }
        let generation = generations[key, default: 0] + 1
        generations[key] = generation
        perFeedPhase[key] = .refreshing

        let task = Task { @MainActor in
            let outcome = await self.performRefresh(feedKey: feedKey, generation: generation, scheduledAt: scheduledAt)
            if self.generations[key] == generation {
                self.inFlight[key] = nil
                self.perFeedPhase[key] = outcome.phase
                if scheduledAt == nil, outcome.phase == .succeeded, self.timerTask != nil {
                    self.restartTimer()
                }
            }
            return outcome
        }
        inFlight[key] = task
        return task
    }

    public func refreshAll() async {
        guard !isSuspended, !isRefreshingAll else { return }
        isRefreshingAll = true
        lastGlobalError = nil
        lastManualOutcomes = nil
        defer { isRefreshingAll = false }

        do {
            let active = try await repository.listSubscriptions(includingCancelled: false)
                .filter { $0.status == .active }
            lastManualOutcomes = await runBounded(active.map(\.feedKey))
        } catch {
            lastGlobalError = String(describing: error)
        }
    }

    public func refreshDueSubscriptions(now: Date = Date()) async {
        guard !isSuspended, backgroundEnabled, allowsScheduledRefresh,
              let period = interval.timeInterval, !Task.isCancelled else { return }
        do {
            let active = try await repository.listSubscriptions(includingCancelled: false)
            let due = active.filter {
                nextDueDate(for: $0, period: period).map { $0 <= now } == true
            }
            _ = await runBounded(due.map(\.feedKey), scheduledAt: now)
        } catch {
            lastGlobalError = String(describing: error)
        }
    }

    // MARK: - Scheduling

    private func restartTimer() {
        stopTimer()
        guard !isSuspended, backgroundEnabled, let period = interval.timeInterval else { return }
        timerTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let delay = await self?.nextWakeDelay(period: period) else { return }
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled else { return }
                await self?.refreshDueSubscriptions()
            }
        }
    }

    private func nextWakeDelay(period: TimeInterval) async -> TimeInterval {
        guard allowsScheduledRefresh,
              let subscriptions = try? await repository.listSubscriptions(includingCancelled: false),
              let next = subscriptions.compactMap({ nextDueDate(for: $0, period: period) }).min() else { return period }
        return max(1, min(period, next.timeIntervalSinceNow))
    }

    private func nextDueDate(for subscription: SubscriptionSnapshot, period: TimeInterval) -> Date? {
        guard subscription.status == .active, subscription.feed != nil else { return nil }
        let regular = subscription.lastRefreshedAt?.addingTimeInterval(period) ?? .distantPast
        let delayed = metadataStore.record(for: subscription)?.nextAttempt(interval: period) ?? .distantPast
        return max(regular, delayed)
    }

    private func runBounded(_ keys: [FeedKey], scheduledAt: Date? = nil) async -> [FeedRefreshOutcome] {
        var outcomes: [FeedRefreshOutcome] = []
        var index = 0
        while !isSuspended, !Task.isCancelled, index < keys.count {
            if scheduledAt != nil && !allowsScheduledRefresh { break }
            let slice = keys[index..<min(index + maxConcurrent, keys.count)]
            let tasks = slice.map { refresh(feedKey: $0, scheduledAt: scheduledAt) }
            for task in tasks {
                outcomes.append(await task.value)
            }
            index += slice.count
        }
        return outcomes
    }

    // MARK: - Per-source refresh

    private func performRefresh(feedKey: FeedKey, generation: UInt64, scheduledAt: Date?) async -> FeedRefreshOutcome {
        func outcome(_ phase: FeedRefreshPhase, newEpisodes: Int = 0) -> FeedRefreshOutcome {
            FeedRefreshOutcome(feedKey: feedKey, generation: generation, phase: phase, newEpisodes: newEpisodes)
        }

        var snapshot: SubscriptionSnapshot?
        do {
            guard let subscription = try await repository.fetchSubscription(feedKey: feedKey),
                  subscription.status == .active, let url = subscription.feed?.canonicalURL else {
                return outcome(.staleDiscarded)
            }
            snapshot = subscription
            try checkCurrent(feedKey, generation: generation)

            let record = metadataStore.record(for: subscription)
            let startedAt = max(scheduledAt ?? .distantPast, Date())
            if let retryAt = record?.serverRetryAt, retryAt > startedAt {
                return outcome(.deferred(until: retryAt))
            }
            if let scheduledAt {
                guard backgroundEnabled, allowsScheduledRefresh, let period = interval.timeInterval,
                      let due = nextDueDate(for: subscription, period: period), due <= scheduledAt else {
                    return outcome(.idle)
                }
            }

            let mode: FeedFetchMode = scheduledAt == nil ? .foreground : .scheduled
            let conditional = record?.conditionalRequest(for: subscription)
            var response = try await fetcher.fetchRefresh(from: url, conditional: conditional, mode: mode)
            try checkCurrent(feedKey, generation: generation)
            if case .notModified(let finalURL, _, let wasConditional) = response {
                if wasConditional, finalURL == conditional?.resourceURL {
                    let checked = try await repository.markRefreshNotModified(matching: subscription)
                    try checkCurrent(feedKey, generation: generation)
                    metadataStore.set(FeedRefreshMetadata(subscription: checked, body: record?.body), for: feedKey)
                    onLibraryChanged()
                    return outcome(.succeeded)
                }
                response = try await fetcher.fetchRefresh(from: url, conditional: nil, mode: mode)
                try checkCurrent(feedKey, generation: generation)
            }
            guard case .body(let data, let finalURL, let validators) = response else {
                throw FeedFetchError.invalidResponse
            }

            let parsed = try RSSFeedParser.parse(data: data)
            try checkCurrent(feedKey, generation: generation)
            let applied = try await repository.applyRefresh(
                feedKey: feedKey, parsed: parsed, finalURL: finalURL, matching: subscription
            )
            try checkCurrent(feedKey, generation: generation)
            // A 304 cannot retry GUID upgrades that are waiting for a download job.
            let body = applied.hasDeferredIdentityUpgrades ? nil : applied.subscription.feed.map {
                FeedRefreshMetadata.Body(
                    finalURL: finalURL,
                    validators: validators,
                    contentUpdatedAt: $0.updatedAt,
                    parserVersion: FeedRefreshMetadata.Body.currentParserVersion
                )
            }
            metadataStore.set(FeedRefreshMetadata(subscription: applied.subscription, body: body), for: feedKey)
            onLibraryChanged()
            onRefreshSucceeded(applied.subscription, applied.newlyInsertedEpisodes)
            return outcome(.succeeded, newEpisodes: applied.newlyInsertedEpisodes.count)
        } catch is CancellationError {
            return outcome(.staleDiscarded)
        } catch {
            guard (try? checkCurrent(feedKey, generation: generation)) != nil else { return outcome(.staleDiscarded) }
            let message = (error as? FeedContractError)?.code
                ?? (error is FeedFetchError ? error.localizedDescription : String(describing: error))
            let failedAt = max(scheduledAt ?? .distantPast, Date())
            let serverRetryAt = (error as? FeedFetchError)?.retryAt.flatMap { $0 > failedAt ? $0 : nil }

            if let subscription = snapshot {
                do {
                    try await repository.markRefreshFailure(matching: subscription, message: message)
                } catch is CancellationError {
                    return outcome(.staleDiscarded)
                } catch {
                    // Backoff also applies when the library cannot save the failure message.
                }
                guard (try? checkCurrent(feedKey, generation: generation)) != nil else { return outcome(.staleDiscarded) }
                if scheduledAt != nil || serverRetryAt != nil {
                    var record = metadataStore.record(for: subscription) ?? FeedRefreshMetadata(subscription: subscription)
                    if scheduledAt != nil {
                        record?.recordScheduledFailure(at: failedAt)
                    }
                    record?.serverRetryAt = serverRetryAt
                    metadataStore.set(record, for: feedKey)
                }
                onLibraryChanged()
            }
            return outcome(serverRetryAt.map { .deferred(until: $0) } ?? .failed(message: message))
        }
    }

    private func checkCurrent(_ feedKey: FeedKey, generation: UInt64) throws {
        try Task.checkCancellation()
        guard !isSuspended, generations[feedKey.rawValue] == generation else { throw CancellationError() }
    }
}
