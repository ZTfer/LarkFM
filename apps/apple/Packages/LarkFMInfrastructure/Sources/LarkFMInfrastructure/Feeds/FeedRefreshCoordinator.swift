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
    private let repository: any SubscriptionRepository
    private let onLibraryChanged: @MainActor () -> Void
    private let onRefreshSucceeded: @MainActor (SubscriptionSnapshot, [EpisodeSnapshot]) -> Void
    private var interval: RefreshInterval
    private var generations: [String: UInt64] = [:]
    private var inFlight: [String: Task<FeedRefreshOutcome, Never>] = [:]
    private var timerTask: Task<Void, Never>?
    private let maxConcurrent: Int

    public init(
        fetcher: any FeedFetching = URLSessionFeedFetcher(),
        repository: any SubscriptionRepository,
        interval: RefreshInterval = RefreshSettings.load(),
        maxConcurrent: Int = 2,
        observeNetwork: Bool = false,
        pauseOnRestrictedNetwork: Bool = RefreshSettings.pauseOnRestrictedNetwork(),
        onLibraryChanged: @escaping @MainActor () -> Void = {},
        onRefreshSucceeded: @escaping @MainActor (SubscriptionSnapshot, [EpisodeSnapshot]) -> Void = { _, _ in }
    ) {
        self.fetcher = fetcher
        self.repository = repository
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
        isSuspended = true
        stopNetworkMonitoring()
        stopTimer()
        let running = inFlight
        for (key, task) in running {
            generations[key, default: 0] += 1
            task.cancel()
        }
        for task in running.values { _ = await task.value }
    }

    public func cancelAndWait(feedKey: FeedKey) async {
        let task = inFlight[feedKey.rawValue]
        invalidate(feedKey: feedKey)
        _ = await task?.value
    }

    public func start() {
        startNetworkMonitoring()
        restartTimer()
        Task { await refreshDueSubscriptions() }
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
        if !wasAllowed && allowsScheduledRefresh { await refreshDueSubscriptions() }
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
        let key = feedKey.rawValue
        if let existing = inFlight[key] {
            return existing
        }
        let generation = generations[key, default: 0] + 1
        generations[key] = generation
        perFeedPhase[key] = .refreshing

        let task = Task { @MainActor in
            defer {
                if self.generations[key] == generation { self.inFlight[key] = nil }
            }
            let outcome = await self.performRefresh(feedKey: feedKey, generation: generation)
            if self.generations[key] == generation {
                self.perFeedPhase[key] = outcome.phase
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
              let period = interval.timeInterval else { return }
        do {
            let active = try await repository.listSubscriptions(includingCancelled: false)
                .filter { $0.status == .active }
            let due = active.filter { sub in
                guard let last = sub.lastRefreshedAt else { return true }
                return now.timeIntervalSince(last) >= period
            }
            _ = await runBounded(due.map(\.feedKey), scheduled: true)
        } catch {
            lastGlobalError = String(describing: error)
        }
    }

    // MARK: - Private

    private func restartTimer() {
        stopTimer()
        guard !isSuspended, backgroundEnabled, let period = interval.timeInterval else { return }
        timerTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(period * 1_000_000_000))
                guard !Task.isCancelled else { return }
                await self?.refreshDueSubscriptions()
            }
        }
    }

    private func runBounded(_ keys: [FeedKey], scheduled: Bool = false) async -> [FeedRefreshOutcome] {
        var outcomes: [FeedRefreshOutcome] = []
        var index = 0
        while !isSuspended, !Task.isCancelled, index < keys.count {
            if scheduled && !allowsScheduledRefresh { break }
            let slice = Array(keys[index..<min(index + maxConcurrent, keys.count)])
            let tasks = slice.map { key in refresh(feedKey: key) }
            for task in tasks {
                outcomes.append(await task.value)
            }
            index += slice.count
        }
        return outcomes
    }

    private func performRefresh(feedKey: FeedKey, generation: UInt64) async -> FeedRefreshOutcome {
        do {
            guard let subscription = try await repository.fetchSubscription(feedKey: feedKey),
                  subscription.status == .active,
                  let url = subscription.feed?.canonicalURL else {
                return FeedRefreshOutcome(feedKey: feedKey, generation: generation, phase: .failed(message: "Not found"))
            }

            let (data, finalURL) = try await fetcher.fetchData(from: url)
            guard generations[feedKey.rawValue] == generation else {
                return FeedRefreshOutcome(feedKey: feedKey, generation: generation, phase: .staleDiscarded)
            }

            let parsed = try RSSFeedParser.parse(data: data)
            guard generations[feedKey.rawValue] == generation else {
                return FeedRefreshOutcome(feedKey: feedKey, generation: generation, phase: .staleDiscarded)
            }

            let applied = try await repository.applyRefresh(
                feedKey: feedKey,
                parsed: parsed,
                finalURL: finalURL
            )
            guard generations[feedKey.rawValue] == generation else {
                return FeedRefreshOutcome(feedKey: feedKey, generation: generation, phase: .staleDiscarded)
            }
            onLibraryChanged()
            onRefreshSucceeded(applied.subscription, applied.newlyInsertedEpisodes)
            return FeedRefreshOutcome(
                feedKey: feedKey, generation: generation, phase: .succeeded,
                newEpisodes: applied.newlyInsertedEpisodes.count
            )
        } catch {
            let message = String(describing: error)
            if generations[feedKey.rawValue] == generation {
                try? await repository.markRefreshFailure(feedKey: feedKey, message: message)
                onLibraryChanged()
            }
            return FeedRefreshOutcome(
                feedKey: feedKey,
                generation: generation,
                phase: generations[feedKey.rawValue] == generation
                    ? .failed(message: message)
                    : .staleDiscarded
            )
        }
    }
}
