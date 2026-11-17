import Foundation
import SwiftData

/// SchemaV2 (M2): episodes, feed aliases, expanded feed metadata.
public enum LarkFMSchemaV2: VersionedSchema {
    public static let versionIdentifier = Schema.Version(2, 0, 0)

    public static var models: [any PersistentModel.Type] {
        [
            FeedRecord.self,
            SubscriptionRecord.self,
            EpisodeRecord.self,
            FeedAliasRecord.self,
        ]
    }
}

public enum LarkFMMigrationPlan: SchemaMigrationPlan {
    /// V4 is intentionally omitted: its model set matches V3 (same SwiftData checksum),
    /// which triggers `Duplicate version checksums across stages detected` at open.
    /// Refresh bookkeeping landed as fields on existing models, not a new entity set.
    public static var schemas: [any VersionedSchema.Type] {
        [
            LarkFMSchemaV1.self,
            LarkFMSchemaV2.self,
            LarkFMSchemaV3.self,
            LarkFMSchemaV5.self,
            LarkFMSchemaV6.self,
            LarkFMSchemaV7.self,
            LarkFMSchemaV8.self,
        ]
    }

    public static var stages: [MigrationStage] {
        [migrateV1toV2, migrateV2toV3, migrateV3toV5, migrateV5toV6, migrateV6toV7, migrateV7toV8]
    }

    static let migrateV1toV2 = MigrationStage.lightweight(
        fromVersion: LarkFMSchemaV1.self,
        toVersion: LarkFMSchemaV2.self
    )

    static let migrateV2toV3 = MigrationStage.lightweight(
        fromVersion: LarkFMSchemaV2.self,
        toVersion: LarkFMSchemaV3.self
    )

    static let migrateV3toV5 = MigrationStage.lightweight(
        fromVersion: LarkFMSchemaV3.self,
        toVersion: LarkFMSchemaV5.self
    )

    static let migrateV5toV6 = MigrationStage.lightweight(
        fromVersion: LarkFMSchemaV5.self,
        toVersion: LarkFMSchemaV6.self
    )

    static let migrateV6toV7 = MigrationStage.lightweight(
        fromVersion: LarkFMSchemaV6.self,
        toVersion: LarkFMSchemaV7.self
    )

    static let migrateV7toV8 = MigrationStage.lightweight(
        fromVersion: LarkFMSchemaV7.self,
        toVersion: LarkFMSchemaV8.self
    )
}
