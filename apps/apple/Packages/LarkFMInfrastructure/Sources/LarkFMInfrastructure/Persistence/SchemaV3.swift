import Foundation
import SwiftData

/// SchemaV3 (E1): episode playback state for resume.
public enum LarkFMSchemaV3: VersionedSchema {
    public static let versionIdentifier = Schema.Version(3, 0, 0)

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
