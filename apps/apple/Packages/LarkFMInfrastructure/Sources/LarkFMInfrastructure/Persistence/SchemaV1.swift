import Foundation
import SwiftData

/// Frozen SchemaV1 for M1. Later model changes must add a new version + migration plan.
public enum LarkFMSchemaV1: VersionedSchema {
    public static let versionIdentifier = Schema.Version(1, 0, 0)

    public static var models: [any PersistentModel.Type] {
        [FeedRecord.self, SubscriptionRecord.self]
    }
}

public enum LarkFMMigrationPlan: SchemaMigrationPlan {
    public static var schemas: [any VersionedSchema.Type] {
        [LarkFMSchemaV1.self]
    }

    public static var stages: [MigrationStage] { [] }
}

@Model
public final class FeedRecord {
    @Attribute(.unique) public var feedKey: String
    public var canonicalURL: String
    public var title: String
    public var author: String?
    public var updatedAt: Date

    @Relationship(deleteRule: .cascade, inverse: \SubscriptionRecord.feed)
    public var subscription: SubscriptionRecord?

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
    public var feed: FeedRecord?

    public init(
        feedKey: String,
        statusRaw: String,
        subscribedAt: Date = Date(),
        feed: FeedRecord? = nil
    ) {
        self.feedKey = feedKey
        self.statusRaw = statusRaw
        self.subscribedAt = subscribedAt
        self.feed = feed
    }
}
