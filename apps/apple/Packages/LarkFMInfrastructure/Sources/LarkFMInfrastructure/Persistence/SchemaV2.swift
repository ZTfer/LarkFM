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
    public static var schemas: [any VersionedSchema.Type] {
        [
            LarkFMSchemaV1.self,
            LarkFMSchemaV2.self,
            LarkFMSchemaV3.self,
            LarkFMSchemaV4.self,
            LarkFMSchemaV5.self,
            LarkFMSchemaV6.self,
        ]
    }

    public static var stages: [MigrationStage] {
        [migrateV1toV2, migrateV2toV3, migrateV3toV4, migrateV4toV5, migrateV5toV6]
    }

    static let migrateV1toV2 = MigrationStage.lightweight(
        fromVersion: LarkFMSchemaV1.self,
        toVersion: LarkFMSchemaV2.self
    )

    static let migrateV2toV3 = MigrationStage.lightweight(
        fromVersion: LarkFMSchemaV2.self,
        toVersion: LarkFMSchemaV3.self
    )

    static let migrateV3toV4 = MigrationStage.lightweight(
        fromVersion: LarkFMSchemaV3.self,
        toVersion: LarkFMSchemaV4.self
    )

    static let migrateV4toV5 = MigrationStage.lightweight(
        fromVersion: LarkFMSchemaV4.self,
        toVersion: LarkFMSchemaV5.self
    )

    static let migrateV5toV6 = MigrationStage.lightweight(
        fromVersion: LarkFMSchemaV5.self,
        toVersion: LarkFMSchemaV6.self
    )
}
