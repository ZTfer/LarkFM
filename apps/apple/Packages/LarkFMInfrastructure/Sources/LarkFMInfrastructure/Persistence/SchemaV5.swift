import Foundation
import SwiftData

/// Frozen schema for stores written with model version 5.
public enum LarkFMSchemaV5: VersionedSchema {
    public static let versionIdentifier = Schema.Version(5, 0, 0)

    public static var models: [any PersistentModel.Type] {
        [
            LarkFMSchemaV4.FeedRecord.self,
            LarkFMSchemaV4.SubscriptionRecord.self,
            LarkFMSchemaV6.EpisodeRecord.self,
            LarkFMSchemaV2.FeedAliasRecord.self,
            LarkFMSchemaV3.EpisodeStateRecord.self,
            QueueEntryRecord.self,
            FavoriteRecord.self,
            ListeningHistoryRecord.self,
        ]
    }

    @Model
    public final class QueueEntryRecord {
        @Attribute(.unique) public var compositeKey: String
        public var feedKey: String
        public var episodeKey: String
        public var identitySourceRaw: String
        public var title: String
        public var enclosureURL: String?
        public var durationMs: Int?
        public var sortIndex: Int

        public init(
            feedKey: String,
            episodeKey: String,
            identitySourceRaw: String,
            title: String,
            enclosureURL: String? = nil,
            durationMs: Int? = nil,
            sortIndex: Int
        ) {
            self.compositeKey = "\(feedKey)|\(episodeKey)"
            self.feedKey = feedKey
            self.episodeKey = episodeKey
            self.identitySourceRaw = identitySourceRaw
            self.title = title
            self.enclosureURL = enclosureURL
            self.durationMs = durationMs
            self.sortIndex = sortIndex
        }
    }

    @Model
    public final class FavoriteRecord {
        @Attribute(.unique) public var compositeKey: String
        public var feedKey: String
        public var episodeKey: String
        public var identitySourceRaw: String
        public var title: String
        public var enclosureURL: String?
        public var durationMs: Int?
        public var favoritedAt: Date

        public init(
            feedKey: String,
            episodeKey: String,
            identitySourceRaw: String,
            title: String,
            enclosureURL: String? = nil,
            durationMs: Int? = nil,
            favoritedAt: Date = Date()
        ) {
            self.compositeKey = "\(feedKey)|\(episodeKey)"
            self.feedKey = feedKey
            self.episodeKey = episodeKey
            self.identitySourceRaw = identitySourceRaw
            self.title = title
            self.enclosureURL = enclosureURL
            self.durationMs = durationMs
            self.favoritedAt = favoritedAt
        }
    }

    @Model
    public final class ListeningHistoryRecord {
        @Attribute(.unique) public var compositeKey: String
        public var feedKey: String
        public var episodeKey: String
        public var identitySourceRaw: String
        public var title: String
        public var enclosureURL: String?
        public var durationMs: Int?
        public var lastListenedAt: Date

        public init(
            feedKey: String,
            episodeKey: String,
            identitySourceRaw: String,
            title: String,
            enclosureURL: String? = nil,
            durationMs: Int? = nil,
            lastListenedAt: Date = Date()
        ) {
            self.compositeKey = "\(feedKey)|\(episodeKey)"
            self.feedKey = feedKey
            self.episodeKey = episodeKey
            self.identitySourceRaw = identitySourceRaw
            self.title = title
            self.enclosureURL = enclosureURL
            self.durationMs = durationMs
            self.lastListenedAt = lastListenedAt
        }
    }
}

/// Populates auto-download fields before V6 makes them required.
enum LarkFMSchemaV5OptionalDownload: VersionedSchema {
    static let versionIdentifier = Schema.Version(5, 1, 0)

    static var models: [any PersistentModel.Type] {
        LarkFMSchemaV5.models.filter {
            $0 != LarkFMSchemaV4.FeedRecord.self && $0 != LarkFMSchemaV4.SubscriptionRecord.self
        } + [FeedRecord.self, SubscriptionRecord.self]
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

        @Relationship(deleteRule: .cascade, inverse: \LarkFMSchemaV5OptionalDownload.SubscriptionRecord.feed)
        public var subscription: LarkFMSchemaV5OptionalDownload.SubscriptionRecord?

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
        public var autoDownloadEnabled: Bool?
        public var autoDownloadLimit: Int?
        public var feed: LarkFMSchemaV5OptionalDownload.FeedRecord?

        public init(
            feedKey: String,
            statusRaw: String,
            subscribedAt: Date = Date(),
            lastRefreshedAt: Date? = nil,
            lastRefreshError: String? = nil,
            autoDownloadEnabled: Bool? = nil,
            autoDownloadLimit: Int? = nil,
            feed: LarkFMSchemaV5OptionalDownload.FeedRecord? = nil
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
}
