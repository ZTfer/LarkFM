import Foundation
import LarkFMCore
import OSLog

struct FeedRefreshMetadata: Codable {
    struct Body: Codable {
        // Bump when existing feeds need to be parsed again to populate new fields.
        static let currentParserVersion = 1

        let finalURL: URL
        let validators: FeedHTTPValidators
        let contentUpdatedAt: Date
        let parserVersion: Int?

        enum CodingKeys: String, CodingKey {
            case finalURL, validators, parserVersion
            case contentUpdatedAt = "refreshedAt"
        }
    }

    let sourceURL: URL
    let subscribedAt: Date
    let contentUpdatedAt: Date
    let lastRefreshedAt: Date?
    var body: Body?
    var consecutiveFailures = 0
    var lastFailedAt: Date?
    var serverRetryAt: Date?

    init?(subscription: SubscriptionSnapshot, body: Body? = nil) {
        guard let feed = subscription.feed else { return nil }
        sourceURL = feed.canonicalURL
        subscribedAt = subscription.subscribedAt
        contentUpdatedAt = feed.updatedAt
        lastRefreshedAt = subscription.lastRefreshedAt
        self.body = body
    }

    func matches(_ subscription: SubscriptionSnapshot) -> Bool {
        subscription.status == .active
            && subscription.feed?.canonicalURL == sourceURL
            && subscription.subscribedAt == subscribedAt
            && subscription.lastRefreshedAt == lastRefreshedAt
    }

    func conditionalRequest(for subscription: SubscriptionSnapshot) -> FeedConditionalRequest? {
        guard subscription.feed?.updatedAt == contentUpdatedAt,
              let body, body.parserVersion == Body.currentParserVersion,
              body.contentUpdatedAt == contentUpdatedAt, !body.validators.isEmpty else { return nil }
        return FeedConditionalRequest(resourceURL: body.finalURL, validators: body.validators)
    }

    mutating func recordScheduledFailure(at date: Date) {
        consecutiveFailures = min(max(0, consecutiveFailures), 31) + 1
        lastFailedAt = date
    }

    func nextAttempt(interval: TimeInterval) -> Date? {
        let backoffAt = lastFailedAt.map { date in
            let exponent = Double(min(max(1, consecutiveFailures), 32) - 1)
            let delay = min(interval * pow(2, exponent), max(interval, 6 * 60 * 60))
            return date.addingTimeInterval(delay)
        }
        return [backoffAt, serverRetryAt].compactMap { $0 }.max()
    }
}

/// Recoverable per-library state. A missing or stale record falls back to a full refresh.
@MainActor
final class FeedRefreshMetadataStore {
    private static let logger = Logger(subsystem: "studio.mellowbit.larkfm", category: "FeedRefresh")
    private let fileURL: URL?
    private var records: [String: FeedRefreshMetadata]

    init(fileURL: URL?) {
        self.fileURL = fileURL
        if let fileURL, let data = try? Data(contentsOf: fileURL),
           let restored = try? JSONDecoder().decode([String: FeedRefreshMetadata].self, from: data) {
            records = restored
        } else {
            records = [:]
        }
    }

    nonisolated static func fileURL(forStore storeURL: URL) -> URL {
        storeURL.appendingPathExtension("feed-refresh.json")
    }

    func record(for subscription: SubscriptionSnapshot) -> FeedRefreshMetadata? {
        guard let record = records[subscription.feedKey.rawValue], record.matches(subscription) else { return nil }
        return record
    }

    func set(_ record: FeedRefreshMetadata?, for feedKey: FeedKey) {
        let key = feedKey.rawValue
        guard record != nil || records[key] != nil else { return }
        records[key] = record
        guard let fileURL else { return }
        do {
            try JSONEncoder().encode(records).write(to: fileURL, options: .atomic)
        } catch {
            Self.logger.error("Could not save feed refresh metadata: \(error.localizedDescription, privacy: .private)")
        }
    }
}
