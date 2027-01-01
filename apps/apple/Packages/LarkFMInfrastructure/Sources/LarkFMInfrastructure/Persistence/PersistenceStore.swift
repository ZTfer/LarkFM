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

    /// App-scoped library path. Never use the unnamed SwiftData `default.store`
    /// (it collides with other apps / stale schemas under Application Support).
    public static func applicationLibrary() throws -> PersistenceStoreConfiguration {
        let support = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let directory = support.appendingPathComponent("LarkFM", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("library.store")
        return PersistenceStoreConfiguration(storeURL: url, inMemory: false)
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
    private let catalogAndDownloadExecutor: DefaultSerialModelExecutor

    private init(configuration: PersistenceStoreConfiguration, container: ModelContainer) {
        self.configuration = configuration
        self.container = container
        // Enqueue, refresh identity upgrades, and podcast deletion share a writer.
        let context = ModelContext(container)
        context.autosaveEnabled = false
        catalogAndDownloadExecutor = DefaultSerialModelExecutor(modelContext: context)
    }

    public static func open(
        _ configuration: PersistenceStoreConfiguration = PersistenceStoreConfiguration()
    ) throws -> PersistenceStore {
        if configuration.forceOpenFailure {
            throw StoreBootstrapError.injectedFailure
        }

        let schema = Schema(versionedSchema: LarkFMSchemaV10.self)
        let modelConfiguration: ModelConfiguration
        if configuration.inMemory {
            // Unique names keep parallel in-memory stores from sharing one
            // unnamed SwiftData container while tests run together.
            let memoryName = "larkfm-memory-" + UUID().uuidString
            modelConfiguration = ModelConfiguration(
                memoryName,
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
            let container = try SwiftDataSchemaGate.withCurrentContainer {
                try ModelContainer(
                    for: schema,
                    migrationPlan: LarkFMMigrationPlan.self,
                    configurations: [modelConfiguration]
                )
            }
            return PersistenceStore(configuration: configuration, container: container)
        } catch {
            throw StoreBootstrapError.openFailed(String(describing: error))
        }
    }

    /// Moves store files aside so a later `open` can create a fresh library.
    /// Does not delete files (product recovery must be user-initiated).
    public static func quarantineStoreFiles(at storeURL: URL) throws {
        let fm = FileManager.default
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let directory = storeURL.deletingLastPathComponent()
        let baseName = storeURL.lastPathComponent
        let suffixes = ["", "-shm", "-wal"]
        for suffix in suffixes {
            let source = directory.appendingPathComponent(baseName + suffix)
            guard fm.fileExists(atPath: source.path) else { continue }
            let destination = directory.appendingPathComponent("\(baseName).quarantine-\(stamp)\(suffix)")
            try fm.moveItem(at: source, to: destination)
        }
        let refreshMetadata = FeedRefreshMetadataStore.fileURL(forStore: storeURL)
        if fm.fileExists(atPath: refreshMetadata.path) {
            let quarantined = directory.appendingPathComponent("\(baseName).quarantine-\(stamp)")
            try? fm.moveItem(at: refreshMetadata, to: FeedRefreshMetadataStore.fileURL(forStore: quarantined))
        }
    }

    public func makeSubscriptionRepository() -> SubscriptionStore {
        SubscriptionStore(modelContainer: container, modelExecutor: catalogAndDownloadExecutor)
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
        DownloadStore(modelContainer: container, modelExecutor: catalogAndDownloadExecutor)
    }

    public func makeSyncStore() -> SyncBookkeepingStore {
        SyncBookkeepingStore(modelContainer: container)
    }
}
