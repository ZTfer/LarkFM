import Foundation
import SwiftData

/// Frozen schema for stores written with model version 4.
public enum LarkFMSchemaV4: VersionedSchema {
    public static let versionIdentifier = Schema.Version(4, 0, 0)

    public static var models: [any PersistentModel.Type] {
        [
            FeedRecord.self,
            SubscriptionRecord.self,
            LarkFMSchemaV6.EpisodeRecord.self,
            LarkFMSchemaV2.FeedAliasRecord.self,
            LarkFMSchemaV3.EpisodeStateRecord.self,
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

        @Relationship(deleteRule: .cascade, inverse: \LarkFMSchemaV4.SubscriptionRecord.feed)
        public var subscription: LarkFMSchemaV4.SubscriptionRecord?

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
        public var feed: LarkFMSchemaV4.FeedRecord?

        public init(
            feedKey: String,
            statusRaw: String,
            subscribedAt: Date = Date(),
            lastRefreshedAt: Date? = nil,
            lastRefreshError: String? = nil,
            feed: LarkFMSchemaV4.FeedRecord? = nil
        ) {
            self.feedKey = feedKey
            self.statusRaw = statusRaw
            self.subscribedAt = subscribedAt
            self.lastRefreshedAt = lastRefreshedAt
            self.lastRefreshError = lastRefreshError
            self.feed = feed
        }
    }
}
