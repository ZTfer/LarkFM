import Foundation
import LarkFMCore
import LarkFMInfrastructure
import Observation

@MainActor
@Observable
final class AddFeedModel {
    enum Phase: Equatable {
        case input
        case loading
        case preview
        case confirming
        case done(alreadySubscribed: Bool)
        case failed(message: String)
    }

    var rawURL: String = ""
    var phase: Phase = .input
    var preview: FeedPreview?
    /// Episode keys selected for import (default: all).
    var selectedEpisodeIDs: Set<String> = []
    var downloadSelected = false

    private let services: ApplicationServices

    init(services: ApplicationServices) {
        self.services = services
    }

    var selectedCount: Int { selectedEpisodeIDs.count }

    func loadPreview() async {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            phase = .failed(message: String(localized: "Enter an RSS URL."))
            return
        }
        phase = .loading
        preview = nil
        selectedEpisodeIDs = []
        do {
            guard let repository = services.subscriptionRepository else {
                phase = .failed(message: String(localized: "Library is not ready."))
                return
            }
            let fetcher = URLSessionFeedFetcher()
            let service = FeedPreviewService(fetcher: fetcher, repository: repository)
            let result = try await service.preview(rawURL: trimmed)
            preview = result
            selectedEpisodeIDs = Set(result.parsed.episodes.map(\.id))
            phase = .preview
        } catch let error as FeedContractError {
            phase = .failed(message: error.code)
        } catch let error as FeedFetchError {
            phase = .failed(message: String(describing: error))
        } catch {
            phase = .failed(message: String(describing: error))
        }
    }

    func selectAllEpisodes() {
        guard let preview else { return }
        selectedEpisodeIDs = Set(preview.parsed.episodes.map(\.id))
    }

    func selectNoneEpisodes() {
        selectedEpisodeIDs = []
    }

    func toggleEpisode(_ id: String) {
        if selectedEpisodeIDs.contains(id) {
            selectedEpisodeIDs.remove(id)
        } else {
            selectedEpisodeIDs.insert(id)
        }
    }

    func confirm() async {
        guard let preview, let repository = services.subscriptionRepository else { return }
        phase = .confirming
        do {
            let selectedEpisodes = preview.parsed.episodes.filter { selectedEpisodeIDs.contains($0.id) }
            let filtered = ParsedFeed(
                title: preview.parsed.title,
                link: preview.parsed.link,
                summary: preview.parsed.summary,
                author: preview.parsed.author,
                artworkURL: preview.parsed.artworkURL,
                episodes: selectedEpisodes,
                skippedCount: preview.parsed.skippedCount + (preview.parsed.episodes.count - selectedEpisodes.count),
                fetchedAt: preview.parsed.fetchedAt
            )
            let subscription = try await repository.confirmSubscribe(
                feedURL: preview.feedURL,
                parsed: filtered
            )
            if downloadSelected {
                let snapshots = selectedEpisodes.map {
                    EpisodeSnapshot(
                        feedKey: subscription.feedKey,
                        episodeKey: $0.episodeKey,
                        title: $0.title,
                        pubDate: $0.pubDate,
                        durationMs: $0.durationMs,
                        enclosureURL: $0.enclosureURL,
                        summary: $0.summary
                    )
                }
                _ = await services.downloadAllVisible(snapshots)
            }
            phase = .done(alreadySubscribed: preview.alreadySubscribed)
            services.libraryRevision &+= 1
            services.syncScheduler?.requestSync()
        } catch {
            phase = .failed(message: String(describing: error))
        }
    }

    func resetToInput() {
        phase = .input
        preview = nil
        selectedEpisodeIDs = []
        downloadSelected = false
    }
}
