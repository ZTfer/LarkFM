import Foundation
import SwiftData

/// Frozen schema for stores written with model version 6.
public enum LarkFMSchemaV6: VersionedSchema {
    public static let versionIdentifier = Schema.Version(6, 0, 0)

    public static var models: [any PersistentModel.Type] {
        [
            FeedRecord.self,
            SubscriptionRecord.self,
            EpisodeRecord.self,
            LarkFMSchemaV2.FeedAliasRecord.self,
            LarkFMSchemaV3.EpisodeStateRecord.self,
            LarkFMSchemaV5.QueueEntryRecord.self,
            LarkFMSchemaV5.FavoriteRecord.self,
            LarkFMSchemaV5.ListeningHistoryRecord.self,
            DownloadAssetRecord.self,
            DownloadJobRecord.self,
        ]
    }

    @Model
    public final class FeedRecord {
        @Attribute(.unique) public var feedKey: String
        public var canonicalURL: String
        public var title: String
        public var author: String?
        public var summary: String?
        public var artworkURL: String?
        public var updatedAt: Date

        @Relationship(deleteRule: .cascade, inverse: \LarkFMSchemaV6.SubscriptionRecord.feed)
        public var subscription: LarkFMSchemaV6.SubscriptionRecord?

        public init(
            feedKey: String,
            canonicalURL: String,
            title: String,
            author: String? = nil,
            summary: String? = nil,
            artworkURL: String? = nil,
            updatedAt: Date = Date()
        ) {
            self.feedKey = feedKey
            self.canonicalURL = canonicalURL
            self.title = title
            self.author = author
            self.summary = summary
            self.artworkURL = artworkURL
            self.updatedAt = updatedAt
        }
    }

    @Model
    public final class SubscriptionRecord {
        @Attribute(.unique) public var feedKey: String
        public var statusRaw: String
        public var subscribedAt: Date
        public var lastRefreshedAt: Date?
        public var lastRefreshError: String?
        public var autoDownloadEnabled: Bool
        public var autoDownloadLimit: Int
        public var feed: LarkFMSchemaV6.FeedRecord?

        public init(
            feedKey: String,
            statusRaw: String,
            subscribedAt: Date = Date(),
            lastRefreshedAt: Date? = nil,
            lastRefreshError: String? = nil,
            autoDownloadEnabled: Bool = false,
            autoDownloadLimit: Int = 1,
            feed: LarkFMSchemaV6.FeedRecord? = nil
        ) {
            self.feedKey = feedKey
            self.statusRaw = statusRaw
            self.subscribedAt = subscribedAt
            self.lastRefreshedAt = lastRefreshedAt
            self.lastRefreshError = lastRefreshError
            self.autoDownloadEnabled = autoDownloadEnabled
            self.autoDownloadLimit = autoDownloadLimit
            if let feed { self.feed = feed }
        }
    }

    @Model
    public final class EpisodeRecord {
        @Attribute(.unique) public var compositeKey: String
        public var feedKey: String
        public var episodeKey: String
        public var identitySourceRaw: String
        public var title: String
        public var guid: String?
        public var link: String?
        public var enclosureURL: String?
        public var pubDate: Date?
        public var durationMs: Int?
        public var summary: String?
        public var author: String?

        public init(
            feedKey: String,
            episodeKey: String,
            identitySourceRaw: String,
            title: String,
            guid: String? = nil,
            link: String? = nil,
            enclosureURL: String? = nil,
            pubDate: Date? = nil,
            durationMs: Int? = nil,
            summary: String? = nil,
            author: String? = nil
        ) {
            self.compositeKey = "\(feedKey)|\(episodeKey)"
            self.feedKey = feedKey
            self.episodeKey = episodeKey
            self.identitySourceRaw = identitySourceRaw
            self.title = title
            self.guid = guid
            self.link = link
            self.enclosureURL = enclosureURL
            self.pubDate = pubDate
            self.durationMs = durationMs
            self.summary = summary
            self.author = author
        }
    }

    @Model
    public final class DownloadAssetRecord {
        @Attribute(.unique) public var compositeKey: String
        public var feedKey: String
        public var episodeKey: String
        public var title: String
        public var enclosureURL: String
        public var relativePath: String?
        public var byteSize: Int64?
        public var isValid: Bool
        public var updatedAt: Date

        public init(
            feedKey: String,
            episodeKey: String,
            title: String,
            enclosureURL: String,
            relativePath: String? = nil,
            byteSize: Int64? = nil,
            isValid: Bool = false,
            updatedAt: Date = Date()
        ) {
            self.compositeKey = "\(feedKey)|\(episodeKey)"
            self.feedKey = feedKey
            self.episodeKey = episodeKey
            self.title = title
            self.enclosureURL = enclosureURL
            self.relativePath = relativePath
            self.byteSize = byteSize
            self.isValid = isValid
            self.updatedAt = updatedAt
        }
    }

    @Model
    public final class DownloadJobRecord {
        @Attribute(.unique) public var compositeKey: String
        public var feedKey: String
        public var episodeKey: String
        public var title: String
        public var enclosureURL: String
        public var statusRaw: String
        public var progress: Double
        public var errorMessage: String?
        public var resumeDataBlob: Data?
        public var updatedAt: Date

        public init(
            feedKey: String,
            episodeKey: String,
            title: String,
            enclosureURL: String,
            statusRaw: String,
            progress: Double = 0,
            errorMessage: String? = nil,
            resumeDataBlob: Data? = nil,
            updatedAt: Date = Date()
        ) {
            self.compositeKey = "\(feedKey)|\(episodeKey)"
            self.feedKey = feedKey
            self.episodeKey = episodeKey
            self.title = title
            self.enclosureURL = enclosureURL
            self.statusRaw = statusRaw
            self.progress = progress
            self.errorMessage = errorMessage
            self.resumeDataBlob = resumeDataBlob
            self.updatedAt = updatedAt
        }
    }
}
