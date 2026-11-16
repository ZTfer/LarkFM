import Foundation
import SwiftData

/// SchemaV4 (M2-04): subscription refresh bookkeeping.
/// Not registered in `LarkFMMigrationPlan` — model set matches V3 (duplicate checksum).
public enum LarkFMSchemaV4: VersionedSchema {
    public static let versionIdentifier = Schema.Version(4, 0, 0)

    public static var models: [any PersistentModel.Type] {
        [
            FeedRecord.self,
            SubscriptionRecord.self,
            EpisodeRecord.self,
            FeedAliasRecord.self,
            EpisodeStateRecord.self,
        ]
    }
}
