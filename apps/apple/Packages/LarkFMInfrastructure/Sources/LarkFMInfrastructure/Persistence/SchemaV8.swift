import Foundation
import SwiftData

/// SchemaV8 (M6 field parity): podcast itunes_id map + episode contentUpdatedAt for LWW.
/// Not registered in `LarkFMMigrationPlan` — model set matches V7 (duplicate checksum).
public enum LarkFMSchemaV8: VersionedSchema {
    public static let versionIdentifier = Schema.Version(8, 0, 0)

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
