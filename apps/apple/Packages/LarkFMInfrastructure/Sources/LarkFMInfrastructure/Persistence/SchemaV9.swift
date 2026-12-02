import SwiftData

/// Frozen schema for stores written before episode artwork was added.
public enum LarkFMSchemaV9: VersionedSchema {
    public static let versionIdentifier = Schema.Version(9, 0, 0)

    public static var models: [any PersistentModel.Type] {
        [
            FeedRecord.self,
            SubscriptionRecord.self,
            LarkFMSchemaV8.EpisodeRecord.self,
            FeedAliasRecord.self,
            EpisodeStateRecord.self,
            QueueEntryRecord.self,
            FavoriteRecord.self,
            ListeningHistoryRecord.self,
            DownloadAssetRecord.self,
            DownloadJobRecord.self,
            CloudPodcastMapRecord.self,
            CloudEpisodeMapRecord.self,
            SyncTombstoneRecord.self,
            SyncMetaRecord.self,
        ]
    }
}
