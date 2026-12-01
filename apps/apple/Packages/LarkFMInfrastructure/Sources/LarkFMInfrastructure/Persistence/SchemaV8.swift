import Foundation
import SwiftData

/// Frozen schema for stores written with model version 8.
public enum LarkFMSchemaV8: VersionedSchema {
    public static let versionIdentifier = Schema.Version(8, 0, 0)

    public static var models: [any PersistentModel.Type] {
        [
            LarkFMSchemaV6.FeedRecord.self,
            LarkFMSchemaV6.SubscriptionRecord.self,
            EpisodeRecord.self,
            LarkFMSchemaV2.FeedAliasRecord.self,
            LarkFMSchemaV3.EpisodeStateRecord.self,
            LarkFMSchemaV5.QueueEntryRecord.self,
            LarkFMSchemaV5.FavoriteRecord.self,
            LarkFMSchemaV5.ListeningHistoryRecord.self,
            LarkFMSchemaV6.DownloadAssetRecord.self,
            LarkFMSchemaV6.DownloadJobRecord.self,
            CloudPodcastMapRecord.self,
            LarkFMSchemaV7.CloudEpisodeMapRecord.self,
            LarkFMSchemaV7.SyncTombstoneRecord.self,
            LarkFMSchemaV7.SyncMetaRecord.self,
        ]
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
        /// Content LWW timestamp (Flutter `Episode.updatedAt` / cloud `updated_at`).
        public var contentUpdatedAt: Date?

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
            author: String? = nil,
            contentUpdatedAt: Date? = nil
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
            self.contentUpdatedAt = contentUpdatedAt
        }
    }

    @Model
    public final class CloudPodcastMapRecord {
        @Attribute(.unique) public var feedKey: String
        @Attribute(.unique) public var cloudPodcastID: String
        public var feedURL: String?
        public var itunesID: String?
        public var updatedAt: Date

        public init(
            feedKey: String,
            cloudPodcastID: String,
            feedURL: String? = nil,
            itunesID: String? = nil,
            updatedAt: Date = Date()
        ) {
            self.feedKey = feedKey
            self.cloudPodcastID = cloudPodcastID
            self.feedURL = feedURL
            self.itunesID = itunesID
            self.updatedAt = updatedAt
        }
    }
}
