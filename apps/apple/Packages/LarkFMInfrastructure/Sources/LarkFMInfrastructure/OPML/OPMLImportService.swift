import Foundation
import LarkFMCore

public struct OPMLImportPlanItem: Hashable, Sendable, Identifiable {
    public var id: String { xmlURL }

    public let title: String
    public let xmlURL: String
    public let alreadySubscribed: Bool

    public init(title: String, xmlURL: String, alreadySubscribed: Bool) {
        self.title = title
        self.xmlURL = xmlURL
        self.alreadySubscribed = alreadySubscribed
    }
}

public struct OPMLImportReport: Hashable, Sendable {
    public let subscribed: Int
    public let skippedExisting: Int
    public let failed: Int
    public let failures: [String]

    public init(subscribed: Int, skippedExisting: Int, failed: Int, failures: [String] = []) {
        self.subscribed = subscribed
        self.skippedExisting = skippedExisting
        self.failed = failed
        self.failures = failures
    }
}

@MainActor
public final class OPMLImportService {
    public static let maxConcurrent = 2

    private let repository: any SubscriptionRepository
    private let fetcher: any FeedFetching

    public init(repository: any SubscriptionRepository, fetcher: any FeedFetching = URLSessionFeedFetcher()) {
        self.repository = repository
        self.fetcher = fetcher
    }

    public func buildPlan(from data: Data) async throws -> [OPMLImportPlanItem] {
        let document = try OPMLCodec.parse(data: data)
        var items: [OPMLImportPlanItem] = []
        var seen = Set<String>()
        for outline in document.outlines {
            let normalized: URL
            do {
                normalized = try FeedURLNormalizer.normalize(outline.xmlURL)
            } catch {
                continue
            }
            let key = normalized.absoluteString
            guard seen.insert(key).inserted else { continue }
            let feedKey = try await repository.resolveFeedKey(for: normalized)
            let existing = try await repository.fetchSubscription(feedKey: feedKey)
            items.append(
                OPMLImportPlanItem(
                    title: outline.title,
                    xmlURL: key,
                    alreadySubscribed: existing?.status == .active
                )
            )
        }
        if items.isEmpty { throw OPMLError.noFeeds }
        return items
    }

    public func importSelected(
        _ items: [OPMLImportPlanItem],
        confirm: (@MainActor (FeedPreview) async throws -> Void)? = nil
    ) async -> OPMLImportReport {
        var subscribed = 0
        var skipped = 0
        var failed = 0
        var failures: [String] = []
        let previewService = FeedPreviewService(fetcher: fetcher, repository: repository)

        let pending = items.filter { !$0.alreadySubscribed }
        skipped = items.count - pending.count

        var index = 0
        while index < pending.count {
            let end = min(index + Self.maxConcurrent, pending.count)
            let slice = Array(pending[index..<end])
            for item in slice {
                do {
                    let preview = try await previewService.preview(rawURL: item.xmlURL)
                    if preview.alreadySubscribed {
                        skipped += 1
                    } else {
                        if let confirm {
                            try await confirm(preview)
                        } else {
                            _ = try await repository.confirmSubscribe(feedURL: preview.feedURL, parsed: preview.parsed)
                        }
                        subscribed += 1
                    }
                } catch {
                    failed += 1
                    failures.append("\(item.title): \(error)")
                }
            }
            index = end
        }

        return OPMLImportReport(
            subscribed: subscribed,
            skippedExisting: skipped,
            failed: failed,
            failures: failures
        )
    }

    public func exportActiveSubscriptions() async throws -> Data {
        let active = try await repository.listSubscriptions(includingCancelled: false)
            .filter { $0.status == .active }
        let outlines = active.compactMap { sub -> OPMLOutline? in
            guard let feed = sub.feed else { return nil }
            return OPMLOutline(title: feed.title, xmlURL: feed.canonicalURL.absoluteString)
        }
        return OPMLCodec.serialize(OPMLDocument(outlines: outlines))
    }
}
