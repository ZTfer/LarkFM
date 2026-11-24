import Foundation
import LarkFMCore
import Observation

@MainActor
@Observable
public final class PlaybackController {
    public private(set) var status: PlaybackStatus = .idle
    public private(set) var current: EpisodePlaybackIdentity?
    public private(set) var sessionID: PlaybackSessionID?
    public private(set) var positionMs: Int = 0
    public private(set) var durationMs: Int?
    public private(set) var rate: Double = PlaybackSettings.preferredRate()
    public private(set) var isCompletedOverride: Bool?

    public var continuousPlay: Bool = PlaybackSettings.continuousPlay() {
        didSet { PlaybackSettings.setContinuousPlay(continuousPlay) }
    }

    public let sleepTimer = SleepTimer()

    private let engine: any PlaybackEngine
    private let stateRepository: any EpisodeStateRepository
    private var queueRepository: (any QueueRepository)?
    private var historyRepository: (any ListeningHistoryRepository)?
    private var lastPersistedAt: Date?
    private var commandTail: Task<Void, Never>?
    private var onNowPlayingChange: (@MainActor () -> Void)?
    private var onEpisodeCompleted: (@MainActor (EpisodePlaybackIdentity) -> Void)?
    private var onQueueItemRemoved: (@MainActor (FeedKey, EpisodeKey) async -> Void)?
    private var localFileURLLookup: (@MainActor (FeedKey, EpisodeKey) async -> URL?)?

    public init(engine: any PlaybackEngine, stateRepository: any EpisodeStateRepository) {
        self.engine = engine
        self.stateRepository = stateRepository
        wireEngine()
        sleepTimer.configure { [weak self] in
            self?.pause()
        }
    }

    public func attach(
        queue: any QueueRepository,
        history: any ListeningHistoryRepository,
        onNowPlayingChange: (@MainActor () -> Void)? = nil,
        onEpisodeCompleted: (@MainActor (EpisodePlaybackIdentity) -> Void)? = nil,
        onQueueItemRemoved: (@MainActor (FeedKey, EpisodeKey) async -> Void)? = nil,
        localFileURL: (@MainActor (FeedKey, EpisodeKey) async -> URL?)? = nil
    ) {
        queueRepository = queue
        historyRepository = history
        self.onNowPlayingChange = onNowPlayingChange
        self.onEpisodeCompleted = onEpisodeCompleted
        self.onQueueItemRemoved = onQueueItemRemoved
        self.localFileURLLookup = localFileURL
    }

    public func play(_ identity: EpisodePlaybackIdentity) {
        enqueue { [weak self] in
            await self?.performPlay(identity, forceRestartIfCompleted: true)
        }
    }

    public func pause() {
        enqueue { [weak self] in
            await self?.performPause()
        }
    }

    public func resume() {
        enqueue { [weak self] in
            await self?.performResume()
        }
    }

    public func seek(toMs positionMs: Int) {
        enqueue { [weak self] in
            await self?.performSeek(toMs: positionMs)
        }
    }

    public func skipBackward() {
        let delta = PlaybackSettings.skipBackSeconds() * 1000
        seek(toMs: max(0, positionMs - delta))
    }

    public func skipForward() {
        let delta = PlaybackSettings.skipForwardSeconds() * 1000
        let cap = durationMs ?? (positionMs + delta)
        seek(toMs: min(cap, positionMs + delta))
    }

    public func setRate(_ newRate: Double) {
        let clamped = PlaybackRateOption(rawValue: newRate)?.rawValue ?? 1.0
        rate = clamped
        PlaybackSettings.setPreferredRate(clamped)
        enqueue { [weak self] in
            self?.engine.setRate(Float(clamped))
            self?.publishNowPlaying()
        }
    }

    public func togglePlayPause() {
        switch status {
        case .playing:
            pause()
        case .paused, .ended:
            if current != nil { resume() }
        case .failed:
            retry()
        default:
            break
        }
    }

    public func retry() {
        guard let current else { return }
        play(current)
    }

    public func markCompleted() {
        enqueue { [weak self] in
            await self?.performMarkCompleted()
        }
    }

    public func markUnplayed() {
        enqueue { [weak self] in
            await self?.performMarkUnplayed()
        }
    }

    public func restoreLastSessionPaused() {
        enqueue { [weak self] in
            await self?.performRestorePaused()
        }
    }

    /// Flushes progress and pauses; awaits the command queue so terminate/background paths can finish.
    public func persistForTermination() async {
        enqueue { [weak self] in
            guard let self else { return }
            await self.flushProgress(force: true)
            self.engine.pause()
            if case .playing = self.status {
                self.status = .paused
            }
            self.publishNowPlaying()
        }
        await waitForPendingCommands()
    }

    public func stopAndClear() {
        enqueue { [weak self] in
            guard let self else { return }
            await self.flushProgress(force: true)
            self.engine.stop()
            self.current = nil
            self.sessionID = nil
            self.positionMs = 0
            self.durationMs = nil
            self.status = .idle
            self.lastPersistedAt = nil
            self.isCompletedOverride = nil
            self.publishNowPlaying()
        }
    }

    public func waitForPendingCommands() async {
        await commandTail?.value
    }

    // MARK: - Private

    private func wireEngine() {
        engine.onPositionMs = { [weak self] ms, session in
            guard let self, self.sessionID == session else { return }
            self.positionMs = ms
            if case .playing = self.status {
                Task { await self.flushProgress(force: false) }
            }
            self.publishNowPlaying()
        }
        engine.onStatus = { [weak self] newStatus, session in
            guard let self, self.sessionID == session else { return }
            self.status = newStatus
            if let duration = self.engine.currentDurationMs() {
                self.durationMs = duration
            }
            self.publishNowPlaying()
        }
        engine.onEnded = { [weak self] session in
            guard let self, self.sessionID == session else { return }
            self.enqueue { [weak self] in
                await self?.handleNaturalEnd(session: session)
            }
        }
    }

    private func enqueue(_ work: @escaping @MainActor () async -> Void) {
        let previous = commandTail
        commandTail = Task { @MainActor in
            _ = await previous?.value
            await work()
        }
    }

    private func handleNaturalEnd(session: PlaybackSessionID) async {
        guard sessionID == session else { return }
        status = .ended
        isCompletedOverride = true
        await flushProgress(force: true, markCompleted: true)
        if let current {
            onEpisodeCompleted?(current)
        }

        let sleepBlocked = sleepTimer.handleEpisodeEnded() || sleepTimer.firedBlockingNext
        if sleepBlocked {
            sleepTimer.clearFiredFlag()
            publishNowPlaying()
            return
        }

        guard continuousPlay, let queueRepository else {
            publishNowPlaying()
            return
        }
        if let next = try? await queueRepository.dequeueFront(),
           let identity = next.playbackIdentity {
            await onQueueItemRemoved?(next.feedKey, next.episodeKey)
            await performPlay(identity, forceRestartIfCompleted: true)
        } else {
            publishNowPlaying()
        }
    }

    private func performPlay(_ identity: EpisodePlaybackIdentity, forceRestartIfCompleted: Bool) async {
        await flushProgress(force: true)

        let session = PlaybackSessionID()
        sessionID = session
        current = identity
        positionMs = 0
        durationMs = identity.durationMs
        status = .loading
        lastPersistedAt = nil
        isCompletedOverride = nil
        engine.setRate(Float(rate))

        // Playing a queued item removes it if still present; notify for sync tombstone.
        let wasQueued = ((try? await queueRepository?.listQueue()) ?? [])
            .contains { $0.feedKey == identity.feedKey && $0.episodeKey == identity.episodeKey }
        try? await queueRepository?.remove(feedKey: identity.feedKey, episodeKey: identity.episodeKey)
        if wasQueued {
            await onQueueItemRemoved?(identity.feedKey, identity.episodeKey)
        }

        do {
            try await engine.load(url: identity.playbackURL, sessionID: session)
            guard sessionID == session else { return }

            let saved = try? await stateRepository.fetchState(
                feedKey: identity.feedKey,
                episodeKey: identity.episodeKey
            )
            if forceRestartIfCompleted, saved?.isCompleted == true {
                try? await stateRepository.markUnplayed(
                    feedKey: identity.feedKey,
                    episodeKey: identity.episodeKey
                )
                positionMs = 0
            } else if let saved, saved.positionMs > 0, saved.isCompleted == false {
                await engine.seek(toMs: saved.positionMs)
                guard sessionID == session else { return }
                positionMs = saved.positionMs
            }

            engine.play()
            guard sessionID == session else { return }
            status = .playing
            await flushProgress(force: true)
            await recordHistory(for: identity)
            publishNowPlaying()
        } catch {
            guard sessionID == session else { return }
            status = .failed(message: String(describing: error))
            publishNowPlaying()
        }
    }

    private func performPause() async {
        engine.pause()
        status = .paused
        positionMs = engine.currentPositionMs()
        await flushProgress(force: true)
        publishNowPlaying()
    }

    private func performResume() async {
        guard current != nil else { return }
        engine.setRate(Float(rate))
        engine.play()
        status = .playing
        publishNowPlaying()
    }

    private func performSeek(toMs target: Int) async {
        guard let session = sessionID else { return }
        let wasPlaying: Bool = {
            if case .playing = status { return true }
            return false
        }()
        await engine.seek(toMs: max(0, target))
        guard sessionID == session else { return }
        positionMs = max(0, target)
        if wasPlaying {
            engine.setRate(Float(rate))
            engine.play()
            status = .playing
        } else {
            engine.pause()
            status = .paused
        }
        await flushProgress(force: true)
        publishNowPlaying()
    }

    private func performMarkCompleted() async {
        guard let current else { return }
        isCompletedOverride = true
        try? await stateRepository.markCompleted(
            feedKey: current.feedKey,
            episodeKey: current.episodeKey
        )
        onEpisodeCompleted?(current)
        publishNowPlaying()
    }

    private func performMarkUnplayed() async {
        guard let current else { return }
        isCompletedOverride = false
        try? await stateRepository.markUnplayed(
            feedKey: current.feedKey,
            episodeKey: current.episodeKey
        )
        let wasPlaying: Bool = {
            if case .playing = status { return true }
            return false
        }()
        await engine.seek(toMs: 0)
        positionMs = 0
        if wasPlaying {
            engine.play()
            status = .playing
        } else if case .ended = status {
            status = .paused
        }
        await flushProgress(force: true)
    }

    private func performRestorePaused() async {
        guard let saved = try? await stateRepository.fetchMostRecentlyPlayed() else {
            status = .idle
            return
        }
        guard let urlString = saved.enclosureURL, let url = URL(string: urlString) else {
            status = .idle
            return
        }

        let localFileURL = await localFileURLLookup?(saved.feedKey, saved.episodeKey)
        let identity = EpisodePlaybackIdentity(
            feedKey: saved.feedKey,
            episodeKey: saved.episodeKey,
            title: saved.title,
            enclosureURL: url,
            durationMs: saved.durationMs,
            localFileURL: localFileURL
        )
        let session = PlaybackSessionID()
        sessionID = session
        current = identity
        status = .loading
        lastPersistedAt = nil
        isCompletedOverride = saved.isCompleted ? true : nil

        do {
            try await engine.load(url: identity.playbackURL, sessionID: session)
            guard sessionID == session else { return }
            await engine.seek(toMs: saved.positionMs)
            guard sessionID == session else { return }
            engine.pause()
            positionMs = saved.positionMs
            durationMs = saved.durationMs ?? engine.currentDurationMs()
            status = .paused
            publishNowPlaying()
        } catch {
            guard sessionID == session else { return }
            status = .failed(message: String(describing: error))
        }
    }

    private func flushProgress(force: Bool, markCompleted: Bool = false) async {
        guard let current, let activeSession = sessionID else { return }
        guard self.sessionID == activeSession else { return }

        let now = Date()
        if !force, !PlaybackProgressPolicy.shouldThrottlePersist(now: now, lastPersistedAt: lastPersistedAt) {
            return
        }
        let position = force ? engine.currentPositionMs() : positionMs
        let duration = engine.currentDurationMs() ?? durationMs ?? current.durationMs

        var completed = markCompleted
        if let override = isCompletedOverride {
            completed = override
        } else if !markCompleted,
                  let existing = try? await stateRepository.fetchState(
                      feedKey: current.feedKey,
                      episodeKey: current.episodeKey
                  ) {
            completed = existing.isCompleted
        }

        let snapshot = EpisodeStateSnapshot(
            feedKey: current.feedKey,
            episodeKey: current.episodeKey,
            positionMs: position,
            durationMs: duration,
            isCompleted: completed,
            lastPlayedAt: now,
            title: current.title,
            enclosureURL: current.enclosureURL.absoluteString
        )
        do {
            try await stateRepository.upsertProgress(snapshot)
            lastPersistedAt = now
            positionMs = position
            durationMs = duration
            await recordHistory(for: current)
        } catch {
            // Keep playing; next tick/pause can retry.
        }
    }

    private func recordHistory(for identity: EpisodePlaybackIdentity) async {
        guard let historyRepository else { return }
        try? await historyRepository.upsertHistory(
            ListeningHistorySnapshot(
                feedKey: identity.feedKey,
                episodeKey: identity.episodeKey,
                title: identity.title,
                enclosureURL: identity.enclosureURL.absoluteString,
                durationMs: identity.durationMs ?? durationMs,
                lastListenedAt: Date()
            )
        )
    }

    private func publishNowPlaying() {
        onNowPlayingChange?()
    }
}
