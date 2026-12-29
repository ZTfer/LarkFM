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
    public private(set) var rate: Double
    public private(set) var isCompletedOverride: Bool?
    public private(set) var resumabilityRevision = 0
    private var lastPublishedResumability: Bool?

    public var continuousPlay: Bool {
        didSet { PlaybackSettings.setContinuousPlay(continuousPlay, defaults: playbackDefaults) }
    }

    public var autoPlayUnplayed: Bool {
        didSet { PlaybackSettings.setAutoPlayUnplayed(autoPlayUnplayed, defaults: playbackDefaults) }
    }

    public let sleepTimer: SleepTimer
    public private(set) var volume: Double

    private let engine: any PlaybackEngine
    private let playbackDefaults: UserDefaults
    private let stateRepository: any EpisodeStateRepository
    private var queueRepository: (any QueueRepository)?
    private var historyRepository: (any ListeningHistoryRepository)?
    private var lastPersistedAt: Date?
    private var hasValidPosition = false
    private var hasStartedPlayback = false
    private var wantsPlayback = false
    private var requiresLocalFile = false
    private(set) var isPlayingLocalFile = false
    private var lastHistoryPosition: Int?
    private var progressWriteQueued = false
    private var explicitPlayRevision = 0
    private var commandTail: Task<Void, Never>?
    private var onNowPlayingChange: (@MainActor () -> Void)?
    private var onEpisodeCompleted: (@MainActor (EpisodePlaybackIdentity) -> Void)?
    private var onQueueItemRemoved: (@MainActor (FeedKey, EpisodeKey) async -> Void)?
    private var localFileURLLookup: (@MainActor (FeedKey, EpisodeKey) async -> URL?)?

    private var nextUnplayed: (@MainActor (Set<String>) async throws -> EpisodePlaybackIdentity?)?

    public init(
        engine: any PlaybackEngine,
        stateRepository: any EpisodeStateRepository,
        sleepTimerDefaults: UserDefaults? = nil,
        playbackDefaults: UserDefaults = .standard
    ) {
        self.engine = engine
        self.stateRepository = stateRepository
        self.playbackDefaults = playbackDefaults
        continuousPlay = PlaybackSettings.continuousPlay(defaults: playbackDefaults)
        autoPlayUnplayed = PlaybackSettings.autoPlayUnplayed(defaults: playbackDefaults)
        rate = PlaybackSettings.preferredRate(defaults: playbackDefaults)
        volume = PlaybackSettings.volume(defaults: playbackDefaults)
        sleepTimer = SleepTimer(defaults: sleepTimerDefaults)
        engine.setVolume(Float(volume))
        wireEngine()
        sleepTimer.configure { [weak self] in
            guard let self, self.status == .playing || self.status == .buffering || self.status == .loading else { return }
            self.pause()
        }
        sleepTimer.restore()
    }

    public func attach(
        queue: any QueueRepository,
        history: any ListeningHistoryRepository,
        onNowPlayingChange: (@MainActor () -> Void)? = nil,
        onEpisodeCompleted: (@MainActor (EpisodePlaybackIdentity) -> Void)? = nil,
        onQueueItemRemoved: (@MainActor (FeedKey, EpisodeKey) async -> Void)? = nil,
        localFileURL: (@MainActor (FeedKey, EpisodeKey) async -> URL?)? = nil,
        nextUnplayed: (@MainActor (Set<String>) async throws -> EpisodePlaybackIdentity?)? = nil
    ) {
        queueRepository = queue
        historyRepository = history
        self.onNowPlayingChange = onNowPlayingChange
        self.onEpisodeCompleted = onEpisodeCompleted
        self.onQueueItemRemoved = onQueueItemRemoved
        self.localFileURLLookup = localFileURL
        self.nextUnplayed = nextUnplayed
    }

    public func play(_ identity: EpisodePlaybackIdentity, requiresLocalFile: Bool = false) {
        wantsPlayback = true
        explicitPlayRevision &+= 1
        let revision = explicitPlayRevision
        sleepTimer.clearFiredFlag()
        enqueue { [weak self] in
            guard let self, self.explicitPlayRevision == revision else { return }
            await self.performPlay(identity, revision: revision, requiresLocalFile: requiresLocalFile)
        }
    }

    public func pause() {
        wantsPlayback = false
        enqueue { [weak self] in
            await self?.performPause()
        }
    }

    public func resume() {
        wantsPlayback = true
        sleepTimer.clearFiredFlag()
        enqueue { [weak self] in
            await self?.performResume()
        }
    }

    public func seek(toMs positionMs: Int) {
        let session = sessionID
        enqueue { [weak self] in
            guard let self, self.sessionID == session else { return }
            await self.performSeek(toMs: positionMs, checksCompletion: true)
        }
    }

    public func skipBackward() {
        skip(byMs: -PlaybackSettings.skipBackSeconds(defaults: playbackDefaults) * 1000)
    }

    public func skipForward() {
        skip(byMs: PlaybackSettings.skipForwardSeconds(defaults: playbackDefaults) * 1000)
    }

    private func skip(byMs delta: Int) {
        enqueue { [weak self] in
            guard let self, self.hasValidPosition else { return }
            let target = max(0, self.engine.currentPositionMs() + delta)
            await self.performSeek(toMs: min(target, self.durationMs ?? target), checksCompletion: false)
        }
    }

    public func setVolume(_ value: Double) {
        guard value.isFinite else { return }
        volume = min(max(value, 0), 1)
        engine.setVolume(Float(volume))
        PlaybackSettings.setVolume(volume, defaults: playbackDefaults)
    }

    public func setRate(_ newRate: Double) {
        let clamped = PlaybackRateOption(rawValue: newRate)?.rawValue ?? 1.0
        rate = clamped
        PlaybackSettings.setPreferredRate(clamped, defaults: playbackDefaults)
        enqueue { [weak self] in
            self?.engine.setRate(Float(clamped))
            self?.publishNowPlaying()
        }
    }

    public func togglePlayPause() {
        switch status {
        case .playing, .buffering, .loading:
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
        play(current, requiresLocalFile: requiresLocalFile)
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
        wantsPlayback = false
        enqueue { [weak self] in
            guard let self else { return }
            await self.flushProgress(force: true)
            self.engine.pause()
            self.publishNowPlaying()
        }
        await waitForPendingCommands()
    }

    public func stopAndClear(checksCompletion: Bool = true) {
        wantsPlayback = false
        enqueue { [weak self] in
            guard let self else { return }
            await self.persistAfterUserAction(checksCompletion: checksCompletion)
            self.engine.stop()
            self.current = nil
            self.isPlayingLocalFile = false
            self.sessionID = nil
            self.positionMs = 0
            self.durationMs = nil
            self.status = .idle
            self.lastPersistedAt = nil
            self.hasValidPosition = false
            self.hasStartedPlayback = false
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
            guard let self, self.sessionID == session, self.hasValidPosition else { return }
            self.positionMs = ms
            if self.status == .playing, !self.progressWriteQueued,
               PlaybackProgressPolicy.shouldThrottlePersist(now: Date(), lastPersistedAt: self.lastPersistedAt) {
                self.progressWriteQueued = true
                self.enqueue { [weak self] in
                    guard let self else { return }
                    defer { self.progressWriteQueued = false }
                    guard self.sessionID == session else { return }
                    await self.flushProgress(force: false)
                }
            }
            self.publishNowPlaying()
        }
        engine.onStatus = { [weak self] newStatus, session in
            guard let self, self.sessionID == session else { return }
            // Engine transitions after a successful load drive the transport state.
            if newStatus == .paused, !self.hasValidPosition { return }
            self.status = newStatus
            if newStatus == .playing { self.hasStartedPlayback = true }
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
        guard sessionID == session, status != .ended else { return }
        let playRevision = explicitPlayRevision
        status = .ended
        isCompletedOverride = true
        await flushProgress(force: true, markCompleted: true)
        guard let ended = current else { return }
        engine.stop()
        hasValidPosition = false
        onEpisodeCompleted?(ended)
        let sleepBlocked = sleepTimer.handleEpisodeEnded() || sleepTimer.hasBlockedAdvance()

        let queued = (try? await queueRepository?.listQueue()) ?? []
        if queued.contains(where: { $0.compositeKey == ended.compositeKey }),
           let queueRepository {
            do {
                try await queueRepository.remove(feedKey: ended.feedKey, episodeKey: ended.episodeKey)
                await onQueueItemRemoved?(ended.feedKey, ended.episodeKey)
            } catch {
                publishNowPlaying()
                return
            }
        }
        guard continuousPlay, wantsPlayback, !sleepBlocked else {
            publishNowPlaying()
            return
        }

        let upcoming = queued.filter { $0.compositeKey != ended.compositeKey }
        let fallbackExclusions = Set(upcoming.map(\.compositeKey)).union([ended.compositeKey])
        var next: EpisodePlaybackIdentity?
        for item in upcoming {
            let local = await localFileURLLookup?(item.feedKey, item.episodeKey)
            let remote = item.playbackIdentity?.enclosureURL
            guard let url = remote ?? local else { continue }
            next = EpisodePlaybackIdentity(
                feedKey: item.feedKey, episodeKey: item.episodeKey, title: item.title,
                enclosureURL: url, durationMs: item.durationMs, localFileURL: local
            )
            break
        }
        if next == nil, autoPlayUnplayed {
            next = try? await nextUnplayed?(fallbackExclusions)
        }
        if let next, explicitPlayRevision == playRevision, wantsPlayback, !sleepTimer.hasBlockedAdvance() {
            await performPlay(next, revision: playRevision)
        } else {
            publishNowPlaying()
        }
    }

    private func performPlay(
        _ identity: EpisodePlaybackIdentity, revision: Int, requiresLocalFile: Bool = false
    ) async {
        if status != .ended { await flushProgress(force: true) }
        let saved = try? await stateRepository.fetchState(feedKey: identity.feedKey, episodeKey: identity.episodeKey)
        guard explicitPlayRevision == revision else { return }
        let position = saved?.isCompleted == false ? (saved?.positionMs ?? 0) : 0
        guard await prepareEpisode(identity, positionMs: position, requiresLocalFile: requiresLocalFile) else { return }

        guard explicitPlayRevision == revision, wantsPlayback, !sleepTimer.hasBlockedAdvance() else {
            engine.pause()
            return
        }
        if saved?.isCompleted == true {
            try? await stateRepository.markUnplayed(feedKey: identity.feedKey, episodeKey: identity.episodeKey)
            isCompletedOverride = false
        }
        guard explicitPlayRevision == revision, wantsPlayback, !sleepTimer.hasBlockedAdvance() else {
            engine.pause()
            return
        }
        engine.play()
        await flushProgress(force: true)
        publishNowPlaying()
    }

    private func prepareEpisode(
        _ identity: EpisodePlaybackIdentity, positionMs start: Int, requiresLocalFile: Bool = false
    ) async -> Bool {
        let session = PlaybackSessionID()
        engine.stop()
        sessionID = session
        current = identity
        self.requiresLocalFile = requiresLocalFile
        isPlayingLocalFile = false
        positionMs = start
        durationMs = identity.durationMs
        status = .loading
        lastPersistedAt = nil
        hasValidPosition = false
        hasStartedPlayback = false
        lastHistoryPosition = nil
        lastPublishedResumability = nil
        isCompletedOverride = nil
        engine.setRate(Float(rate))
        publishNowPlaying()

        do {
            let local: URL?
            if let localFileURLLookup {
                local = await localFileURLLookup(identity.feedKey, identity.episodeKey)
            } else {
                local = identity.localFileURL
            }
            if requiresLocalFile, local == nil { throw PlaybackEngineError.downloadMissing }
            do {
                let source = local ?? identity.enclosureURL
                try await engine.load(url: source, sessionID: session)
                isPlayingLocalFile = source.isFileURL
            } catch {
                guard !requiresLocalFile, local != nil, !identity.enclosureURL.isFileURL else { throw error }
                try await engine.load(url: identity.enclosureURL, sessionID: session)
            }
            if start > 0, !(await engine.seek(toMs: start)) {
                throw PlaybackEngineError.seekFailed
            }
            if case .failed(let message) = status {
                engine.stop()
                status = .failed(message: message)
                publishNowPlaying()
                return false
            }
            hasValidPosition = true
            durationMs = engine.currentDurationMs() ?? durationMs
            return true
        } catch {
            engine.stop()
            status = .failed(message: error.localizedDescription)
            publishNowPlaying()
            return false
        }
    }

    private func performPause() async {
        guard hasValidPosition, engine.boundSessionID == sessionID else { return }
        engine.pause()
        await flushProgress(force: true)
        publishNowPlaying()
    }

    private func performResume() async {
        guard wantsPlayback, let current else { return }
        if status == .ended || !hasValidPosition || engine.boundSessionID != sessionID {
            await performPlay(current, revision: explicitPlayRevision, requiresLocalFile: requiresLocalFile)
            return
        }
        if case .failed = status {
            await performPlay(current, revision: explicitPlayRevision, requiresLocalFile: requiresLocalFile)
            return
        }
        engine.setRate(Float(rate))
        engine.play()
        publishNowPlaying()
    }

    private func performSeek(toMs target: Int, checksCompletion: Bool) async {
        guard let current else { return }
        if !hasValidPosition {
            guard status == .ended || status == .paused,
                  await prepareEpisode(current, positionMs: max(0, target), requiresLocalFile: requiresLocalFile) else { return }
            engine.pause()
        } else {
            guard await engine.seek(toMs: max(0, target)) else { return }
        }
        positionMs = engine.currentPositionMs()
        await persistAfterUserAction(checksCompletion: checksCompletion, explicitPositionChange: true)
        publishNowPlaying()
    }

    private func persistAfterUserAction(checksCompletion: Bool, explicitPositionChange: Bool = false) async {
        guard status != .ended, hasValidPosition else { return }
        let reachedEnd = checksCompletion && isCompletedOverride != true
            && PlaybackProgressPolicy.isFinished(
                positionMs: engine.currentPositionMs(),
                durationMs: engine.currentDurationMs() ?? durationMs
            )
        if reachedEnd { isCompletedOverride = true }
        await flushProgress(force: true, markCompleted: reachedEnd, explicitPositionChange: explicitPositionChange)
        if reachedEnd, let current { onEpisodeCompleted?(current) }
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
        positionMs = 0
        if status == .ended {
            status = .paused
        } else if hasValidPosition, !(await engine.seek(toMs: 0)) {
            engine.stop()
            hasValidPosition = false
            status = .paused
        }
        publishNowPlaying()
    }

    private func resumableEpisode() async throws -> (EpisodeStateSnapshot, EpisodePlaybackIdentity)? {
        let limit = 50
        var offset = 0
        while !Task.isCancelled {
            let states = try await stateRepository.listResumableStates(limit: limit, offset: offset)
            for saved in states {
                let local = await localFileURLLookup?(saved.feedKey, saved.episodeKey)
                let remote = saved.enclosureURL.flatMap(URL.init(string:)).flatMap { url in
                    url.host != nil && (url.scheme == "http" || url.scheme == "https") ? url : nil
                }
                guard let enclosure = remote ?? local else { continue }
                return (saved, EpisodePlaybackIdentity(
                    feedKey: saved.feedKey, episodeKey: saved.episodeKey, title: saved.title,
                    enclosureURL: enclosure, durationMs: saved.durationMs, localFileURL: local
                ))
            }
            if states.count < limit { break }
            offset += states.count
        }
        return nil
    }

    private func performRestorePaused() async {
        guard let (saved, identity) = try? await resumableEpisode() else {
            status = .idle
            return
        }

        guard await prepareEpisode(identity, positionMs: saved.positionMs) else { return }
        engine.pause()
        publishNowPlaying()
    }

    private func flushProgress(
        force: Bool,
        markCompleted: Bool = false,
        explicitPositionChange: Bool = false
    ) async {
        guard let current, let activeSession = sessionID, hasValidPosition,
              engine.boundSessionID == activeSession,
              hasStartedPlayback || markCompleted || explicitPositionChange else { return }

        let now = Date()
        if !force, !PlaybackProgressPolicy.shouldThrottlePersist(now: now, lastPersistedAt: lastPersistedAt) {
            return
        }
        let position = engine.currentPositionMs()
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
            let resumable = position > 0 && !completed
            if lastPublishedResumability != resumable {
                lastPublishedResumability = resumable
                resumabilityRevision &+= 1
            }
            positionMs = position
            durationMs = duration
            if hasStartedPlayback, lastHistoryPosition != position {
                lastHistoryPosition = position
                if !explicitPositionChange { await recordHistory(for: current) }
            }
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
