import Foundation
import LarkFMCore
import SwiftData

public enum StoreBootstrapError: Error, Sendable, Equatable {
    case openFailed(String)
    case injectedFailure
}

public struct PersistenceStoreConfiguration: Sendable {
    public let storeURL: URL?
    public let inMemory: Bool
    /// When true, `open()` fails without creating or deleting any store files.
    public let forceOpenFailure: Bool

    public init(
        storeURL: URL? = nil,
        inMemory: Bool = false,
        forceOpenFailure: Bool = false
    ) {
        self.storeURL = storeURL
        self.inMemory = inMemory
        self.forceOpenFailure = forceOpenFailure
    }

    public static func temporaryDisk() throws -> PersistenceStoreConfiguration {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("LarkFM-M2-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("library.store")
        return PersistenceStoreConfiguration(storeURL: url, inMemory: false)
    }
}

public final class PersistenceStore: Sendable {
    public let configuration: PersistenceStoreConfiguration
    public let container: ModelContainer

    private init(configuration: PersistenceStoreConfiguration, container: ModelContainer) {
        self.configuration = configuration
        self.container = container
    }

    public static func open(
        _ configuration: PersistenceStoreConfiguration = PersistenceStoreConfiguration()
    ) throws -> PersistenceStore {
        if configuration.forceOpenFailure {
            throw StoreBootstrapError.injectedFailure
        }

        let schema = Schema(versionedSchema: LarkFMSchemaV6.self)
        let modelConfiguration: ModelConfiguration
        if configuration.inMemory {
            modelConfiguration = ModelConfiguration(
                schema: schema,
                isStoredInMemoryOnly: true,
                cloudKitDatabase: .none
            )
        } else if let storeURL = configuration.storeURL {
            modelConfiguration = ModelConfiguration(
                schema: schema,
                url: storeURL,
                cloudKitDatabase: .none
            )
        } else {
            modelConfiguration = ModelConfiguration(
                schema: schema,
                isStoredInMemoryOnly: false,
                cloudKitDatabase: .none
            )
        }

        do {
            let container = try ModelContainer(
                for: schema,
                migrationPlan: LarkFMMigrationPlan.self,
                configurations: [modelConfiguration]
            )
            return PersistenceStore(configuration: configuration, container: container)
        } catch {
            throw StoreBootstrapError.openFailed(String(describing: error))
        }
    }

    public func makeSubscriptionRepository() -> SubscriptionStore {
        SubscriptionStore(modelContainer: container)
    }

    public func makeEpisodeStateRepository() -> EpisodeStateStore {
        EpisodeStateStore(modelContainer: container)
    }

    public func makeQueueRepository() -> QueueStore {
        QueueStore(modelContainer: container)
    }

    public func makeFavoriteRepository() -> FavoriteStore {
        FavoriteStore(modelContainer: container)
    }

    public func makeListeningHistoryRepository() -> ListeningHistoryStore {
        ListeningHistoryStore(modelContainer: container)
    }

    public func makeDownloadRepository() -> DownloadStore {
        DownloadStore(modelContainer: container)
    }
}
