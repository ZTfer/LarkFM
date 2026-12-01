import Foundation
import SwiftData

/// Frozen schema for stores written with model version 1.
public enum LarkFMSchemaV1: VersionedSchema {
    public static let versionIdentifier = Schema.Version(1, 0, 0)

    public static var models: [any PersistentModel.Type] {
        [
            FeedRecord.self,
            SubscriptionRecord.self,
        ]
    }

    @Model
    public final class FeedRecord {
        @Attribute(.unique) public var feedKey: String
        public var canonicalURL: String
        public var title: String
        public var author: String?
        public var updatedAt: Date

        @Relationship(deleteRule: .cascade, inverse: \LarkFMSchemaV1.SubscriptionRecord.feed)
        public var subscription: LarkFMSchemaV1.SubscriptionRecord?

        public init(
            feedKey: String,
            canonicalURL: String,
            title: String,
            author: String? = nil,
            updatedAt: Date = Date()
        ) {
            self.feedKey = feedKey
            self.canonicalURL = canonicalURL
            self.title = title
            self.author = author
            self.updatedAt = updatedAt
        }
    }

    @Model
    public final class SubscriptionRecord {
        @Attribute(.unique) public var feedKey: String
        public var statusRaw: String
        public var subscribedAt: Date
        public var feed: LarkFMSchemaV1.FeedRecord?

        public init(
            feedKey: String,
            statusRaw: String,
            subscribedAt: Date = Date(),
            feed: LarkFMSchemaV1.FeedRecord? = nil
        ) {
            self.feedKey = feedKey
            self.statusRaw = statusRaw
            self.subscribedAt = subscribedAt
            self.feed = feed
        }
    }
}
