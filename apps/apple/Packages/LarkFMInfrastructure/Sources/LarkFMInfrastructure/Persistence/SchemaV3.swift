import Foundation
import SwiftData

/// Frozen schema for stores written with model version 3.
public enum LarkFMSchemaV3: VersionedSchema {
    public static let versionIdentifier = Schema.Version(3, 0, 0)

    public static var models: [any PersistentModel.Type] {
        [
            LarkFMSchemaV2.FeedRecord.self,
            LarkFMSchemaV2.SubscriptionRecord.self,
            LarkFMSchemaV6.EpisodeRecord.self,
            LarkFMSchemaV2.FeedAliasRecord.self,
            EpisodeStateRecord.self,
        ]
    }

    @Model
    public final class EpisodeStateRecord {
        @Attribute(.unique) public var compositeKey: String
        public var feedKey: String
        public var episodeKey: String
        public var identitySourceRaw: String
        public var positionMs: Int
        public var durationMs: Int?
        public var isCompleted: Bool
        public var lastPlayedAt: Date
        public var title: String
        public var enclosureURL: String?

        public init(
            feedKey: String,
            episodeKey: String,
            identitySourceRaw: String,
            positionMs: Int,
            durationMs: Int? = nil,
            isCompleted: Bool = false,
            lastPlayedAt: Date = Date(),
            title: String = "",
            enclosureURL: String? = nil
        ) {
            self.compositeKey = "\(feedKey)|\(episodeKey)"
            self.feedKey = feedKey
            self.episodeKey = episodeKey
            self.identitySourceRaw = identitySourceRaw
            self.positionMs = positionMs
            self.durationMs = durationMs
            self.isCompleted = isCompleted
            self.lastPlayedAt = lastPlayedAt
            self.title = title
            self.enclosureURL = enclosureURL
        }
    }
}
