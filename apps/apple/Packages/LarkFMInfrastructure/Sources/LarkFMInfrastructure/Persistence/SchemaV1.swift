import Foundation
import SwiftData

/// Frozen SchemaV1 (M1). Do not mutate model shapes here; extend via SchemaV2+.
public enum LarkFMSchemaV1: VersionedSchema {
    public static let versionIdentifier = Schema.Version(1, 0, 0)

    public static var models: [any PersistentModel.Type] {
        [FeedRecord.self, SubscriptionRecord.self]
    }
}
