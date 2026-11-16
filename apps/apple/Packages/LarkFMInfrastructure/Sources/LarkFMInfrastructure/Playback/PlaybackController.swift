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

    private let engine: any PlaybackEngine
    private let stateRepository: any EpisodeStateRepository
    private var lastPersistedAt: Date?
    private var commandTail: Task<Void, Never>?

    public init(engine: any PlaybackEngine, stateRepository: any EpisodeStateRepository) {
        self.engine = engine
        self.stateRepository = stateRepository
        wireEngine()
    }

    public func play(_ identity: EpisodePlaybackIdentity) {
        enqueue { [weak self] in
            await self?.performPlay(identity)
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

    public func togglePlayPause() {
        switch status {
        case .playing:
            pause()
        case .paused, .ended:
            if current != nil {
                resume()
            }
        default:
            break
        }
    }

    /// Restore most recent episode to saved position, remaining paused.
    public func restoreLastSessionPaused() {
        enqueue { [weak self] in
            await self?.performRestorePaused()
        }
    }

    /// Best-effort persist on app termination.
    public func persistForTermination() {
        enqueue { [weak self] in
            guard let self else { return }
            await self.flushProgress(force: true)
            self.engine.pause()
            if case .playing = self.status {
                self.status = .paused
            }
        }
    }

    /// Stop playback and clear current item (podcast delete).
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
        }
    }

    /// Await queued commands (tests / orderly shutdown).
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
        }
        engine.onStatus = { [weak self] newStatus, session in
            guard let self, self.sessionID == session else { return }
            self.status = newStatus
            if let duration = self.engine.currentDurationMs() {
                self.durationMs = duration
            }
        }
        engine.onEnded = { [weak self] session in
            guard let self, self.sessionID == session else { return }
            self.status = .ended
            Task { await self.flushProgress(force: true, markCompleted: true) }
        }
    }

    private func enqueue(_ work: @escaping @MainActor () async -> Void) {
        let previous = commandTail
        commandTail = Task { @MainActor in
            _ = await previous?.value
            await work()
        }
    }

    private func performPlay(_ identity: EpisodePlaybackIdentity) async {
        await flushProgress(force: true)

        let session = PlaybackSessionID()
        sessionID = session
        current = identity
        positionMs = 0
        durationMs = identity.durationMs
        status = .loading
        lastPersistedAt = nil

        do {
            try await engine.load(url: identity.enclosureURL, sessionID: session)
            guard sessionID == session else { return }

            let saved = try? await stateRepository.fetchState(
                feedKey: identity.feedKey,
                episodeKey: identity.episodeKey
            )
            if let saved, saved.positionMs > 0 {
                await engine.seek(toMs: saved.positionMs)
                guard sessionID == session else { return }
                positionMs = saved.positionMs
            }

            engine.play()
            guard sessionID == session else { return }
            status = .playing
            await flushProgress(force: true)
        } catch {
            guard sessionID == session else { return }
            status = .failed(message: String(describing: error))
        }
    }

    private func performPause() async {
        engine.pause()
        status = .paused
        positionMs = engine.currentPositionMs()
        await flushProgress(force: true)
    }

    private func performResume() async {
        guard current != nil else { return }
        engine.play()
        status = .playing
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
            engine.play()
            status = .playing
        } else {
            engine.pause()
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

        let identity = EpisodePlaybackIdentity(
            feedKey: saved.feedKey,
            episodeKey: saved.episodeKey,
            title: saved.title,
            enclosureURL: url,
            durationMs: saved.durationMs
        )
        let session = PlaybackSessionID()
        sessionID = session
        current = identity
        status = .loading
        lastPersistedAt = nil

        do {
            try await engine.load(url: url, sessionID: session)
            guard sessionID == session else { return }
            await engine.seek(toMs: saved.positionMs)
            guard sessionID == session else { return }
            engine.pause()
            positionMs = saved.positionMs
            durationMs = saved.durationMs ?? engine.currentDurationMs()
            status = .paused
        } catch {
            guard sessionID == session else { return }
            status = .failed(message: String(describing: error))
        }
    }

    private func flushProgress(force: Bool, markCompleted: Bool = false) async {
        guard let current, let activeSession = sessionID else { return }
        // Session still current (stale async work must not write).
        guard self.sessionID == activeSession else { return }

        let now = Date()
        if !force, !PlaybackProgressPolicy.shouldThrottlePersist(now: now, lastPersistedAt: lastPersistedAt) {
            return
        }
        let position = force ? engine.currentPositionMs() : positionMs
        let duration = engine.currentDurationMs() ?? durationMs ?? current.durationMs
        let snapshot = EpisodeStateSnapshot(
            feedKey: current.feedKey,
            episodeKey: current.episodeKey,
            positionMs: position,
            durationMs: duration,
            isCompleted: markCompleted,
            lastPlayedAt: now,
            title: current.title,
            enclosureURL: current.enclosureURL.absoluteString
        )
        do {
            try await stateRepository.upsertProgress(snapshot)
            lastPersistedAt = now
            positionMs = position
            durationMs = duration
        } catch {
            // Keep playing; next tick/pause can retry.
        }
    }
}
