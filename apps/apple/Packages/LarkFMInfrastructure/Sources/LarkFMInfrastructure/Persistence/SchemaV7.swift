import Foundation
import SwiftData

/// SchemaV7 (M6): cloud id maps, sync tombstones, sync meta.
public enum LarkFMSchemaV7: VersionedSchema {
    public static let versionIdentifier = Schema.Version(7, 0, 0)

    public static var models: [any PersistentModel.Type] {
        [
            FeedRecord.self,
            SubscriptionRecord.self,
            EpisodeRecord.self,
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
