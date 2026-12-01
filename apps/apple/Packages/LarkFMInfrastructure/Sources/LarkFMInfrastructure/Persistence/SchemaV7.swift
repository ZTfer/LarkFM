import Foundation
import SwiftData

/// Frozen schema for stores written with model version 7.
public enum LarkFMSchemaV7: VersionedSchema {
    public static let versionIdentifier = Schema.Version(7, 0, 0)

    public static var models: [any PersistentModel.Type] {
        [
            LarkFMSchemaV6.FeedRecord.self,
            LarkFMSchemaV6.SubscriptionRecord.self,
            LarkFMSchemaV6.EpisodeRecord.self,
            LarkFMSchemaV2.FeedAliasRecord.self,
            LarkFMSchemaV3.EpisodeStateRecord.self,
            LarkFMSchemaV5.QueueEntryRecord.self,
            LarkFMSchemaV5.FavoriteRecord.self,
            LarkFMSchemaV5.ListeningHistoryRecord.self,
            LarkFMSchemaV6.DownloadAssetRecord.self,
            LarkFMSchemaV6.DownloadJobRecord.self,
            CloudPodcastMapRecord.self,
            CloudEpisodeMapRecord.self,
            SyncTombstoneRecord.self,
            SyncMetaRecord.self,
        ]
    }

    @Model
    public final class CloudPodcastMapRecord {
        @Attribute(.unique) public var feedKey: String
        @Attribute(.unique) public var cloudPodcastID: String
        public var feedURL: String?
        public var updatedAt: Date

        public init(feedKey: String, cloudPodcastID: String, feedURL: String? = nil, updatedAt: Date = Date()) {
            self.feedKey = feedKey
            self.cloudPodcastID = cloudPodcastID
            self.feedURL = feedURL
            self.updatedAt = updatedAt
        }
    }

    @Model
    public final class CloudEpisodeMapRecord {
        @Attribute(.unique) public var compositeKey: String
        public var feedKey: String
        public var episodeKey: String
        @Attribute(.unique) public var cloudEpisodeID: String
        public var cloudPodcastID: String
        public var updatedAt: Date

        public init(
            compositeKey: String,
            feedKey: String,
            episodeKey: String,
            cloudEpisodeID: String,
            cloudPodcastID: String,
            updatedAt: Date = Date()
        ) {
            self.compositeKey = compositeKey
            self.feedKey = feedKey
            self.episodeKey = episodeKey
            self.cloudEpisodeID = cloudEpisodeID
            self.cloudPodcastID = cloudPodcastID
            self.updatedAt = updatedAt
        }
    }

    @Model
    public final class SyncTombstoneRecord {
        public var kindRaw: String
        public var cloudID: String
        public var userID: String
        public var createdAt: Date

        public init(kindRaw: String, cloudID: String, userID: String, createdAt: Date = Date()) {
            self.kindRaw = kindRaw
            self.cloudID = cloudID
            self.userID = userID
            self.createdAt = createdAt
        }
    }

    @Model
    public final class SyncMetaRecord {
        public var userID: String
        public var key: String
        public var value: String

        public init(userID: String, key: String, value: String) {
            self.userID = userID
            self.key = key
            self.value = value
        }
    }
}
