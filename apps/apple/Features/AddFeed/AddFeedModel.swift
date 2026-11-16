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

    private let services: ApplicationServices

    init(services: ApplicationServices) {
        self.services = services
    }

    func loadPreview() async {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            phase = .failed(message: "Enter an RSS URL.")
            return
        }
        phase = .loading
        preview = nil
        do {
            guard let repository = services.subscriptionRepository else {
                phase = .failed(message: "Library is not ready.")
                return
            }
            let fetcher = URLSessionFeedFetcher()
            let service = FeedPreviewService(fetcher: fetcher, repository: repository)
            let result = try await service.preview(rawURL: trimmed)
            preview = result
            phase = .preview
        } catch let error as FeedContractError {
            phase = .failed(message: error.code)
        } catch let error as FeedFetchError {
            phase = .failed(message: String(describing: error))
        } catch {
            phase = .failed(message: String(describing: error))
        }
    }

    func confirm() async {
        guard let preview, let repository = services.subscriptionRepository else { return }
        phase = .confirming
        do {
            _ = try await repository.confirmSubscribe(feedURL: preview.feedURL, parsed: preview.parsed)
            phase = .done(alreadySubscribed: preview.alreadySubscribed)
            services.libraryRevision &+= 1
        } catch {
            phase = .failed(message: String(describing: error))
        }
    }

    func resetToInput() {
        phase = .input
        preview = nil
    }
}
