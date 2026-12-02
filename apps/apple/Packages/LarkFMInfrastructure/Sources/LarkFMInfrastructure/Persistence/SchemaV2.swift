import Foundation
import SwiftData

/// Frozen schema for stores written with model version 2.
public enum LarkFMSchemaV2: VersionedSchema {
    public static let versionIdentifier = Schema.Version(2, 0, 0)

    public static var models: [any PersistentModel.Type] {
        [
            FeedRecord.self,
            SubscriptionRecord.self,
            LarkFMSchemaV6.EpisodeRecord.self,
            FeedAliasRecord.self,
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

        @Relationship(deleteRule: .cascade, inverse: \LarkFMSchemaV2.SubscriptionRecord.feed)
        public var subscription: LarkFMSchemaV2.SubscriptionRecord?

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
        public var feed: LarkFMSchemaV2.FeedRecord?

        public init(
            feedKey: String,
            statusRaw: String,
            subscribedAt: Date = Date(),
            feed: LarkFMSchemaV2.FeedRecord? = nil
        ) {
            self.feedKey = feedKey
            self.statusRaw = statusRaw
            self.subscribedAt = subscribedAt
            self.feed = feed
        }
    }

    @Model
    public final class FeedAliasRecord {
        @Attribute(.unique) public var aliasURL: String
        public var feedKey: String
        public var createdAt: Date

        public init(
            aliasURL: String,
            feedKey: String,
            createdAt: Date = Date()
        ) {
            self.aliasURL = aliasURL
            self.feedKey = feedKey
            self.createdAt = createdAt
        }
    }
}

public enum LarkFMMigrationPlan: SchemaMigrationPlan {
    public static var schemas: [any VersionedSchema.Type] {
        [
            LarkFMSchemaV1.self,
            LarkFMSchemaV2.self,
            LarkFMSchemaV3.self,
            LarkFMSchemaV4.self,
            LarkFMSchemaV5.self,
            LarkFMSchemaV5OptionalDownload.self,
            LarkFMSchemaV6.self,
            LarkFMSchemaV7.self,
            LarkFMSchemaV8.self,
            LarkFMSchemaV9.self,
            LarkFMSchemaV10.self,
        ]
    }

    public static var stages: [MigrationStage] {
        zip(schemas, schemas.dropFirst()).map { source, destination in
            if source.versionIdentifier == LarkFMSchemaV5OptionalDownload.versionIdentifier {
                return .custom(fromVersion: source, toVersion: destination, willMigrate: { context in
                    let rows = try context.fetch(FetchDescriptor<LarkFMSchemaV5OptionalDownload.SubscriptionRecord>())
                    for row in rows {
                        row.autoDownloadEnabled = row.autoDownloadEnabled ?? false
                        row.autoDownloadLimit = row.autoDownloadLimit ?? 1
                    }
                    try context.save()
                }, didMigrate: nil)
            }
            return .lightweight(fromVersion: source, toVersion: destination)
        }
    }
}
