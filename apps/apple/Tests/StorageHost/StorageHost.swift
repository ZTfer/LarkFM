import LarkFMCore
import LarkFMInfrastructure
import SwiftUI

// Separate sandbox and bundle ID keep UI tests away from the user's library and artwork.
@main
struct StorageHost: App {
    private let artworkURL = URL(string: "https://example.invalid/art")!
    @State private var services: ApplicationServices?
    @State private var mode: StorageMode = .episodes
    @State private var error: String?

    var body: some Scene {
        WindowGroup {
            VStack {
                if let error {
                    Text(error)
                } else if let services {
                    DownloadsView(services: services, subscriptions: [], mode: $mode, onOpen: { _ in })
                    Button("Download another episode") {
                        Task {
                            _ = await services.downloadCoordinator?.enqueue(
                                feedKey: FeedKey(rawValue: "Test Podcast"),
                                episodeKey: EpisodeKey(rawValue: "new", source: .guid),
                                title: "New Episode",
                                enclosureURL: "https://example.invalid/new"
                            )
                        }
                    }
                    .accessibilityIdentifier("larkfm.storageHost.downloadAnother")
                    Button("Cache artwork") {
                        do {
                            // An unannounced size change distinguishes an artwork-only
                            // refresh from a full scan of the audio directory.
                            guard let files = services.downloadFileStore,
                                  let path = services.downloadCoordinator?.assets.first?.relativePath
                            else { throw CocoaError(.fileNoSuchFile) }
                            try Data(count: 4_000).write(to: files.absoluteURL(relativePath: path))
                            try cache().store(Data(count: 1_000_000), for: artworkURL)
                            NotificationCenter.default.post(
                                name: ArtworkImageLoader.diskCacheDidChange, object: ArtworkImageLoader.shared
                            )
                        } catch { self.error = error.localizedDescription }
                    }
                    .accessibilityIdentifier("larkfm.storageHost.cacheArtwork")
                } else {
                    ProgressView().task {
                        do { try await prepare() } catch { self.error = error.localizedDescription }
                    }
                }
            }
            .frame(width: 400, height: 480)
        }
    }

    private func cache() throws -> ArtworkDiskCache {
        guard let cache = ArtworkDiskCache.defaultCache(),
              cache.rootURL.pathComponents.contains("studio.mellowbit.larkfm.StorageHost")
        else { throw CocoaError(.fileWriteNoPermission) }
        return cache
    }

    private func prepare() async throws {
        let cache = try cache()
        cache.remove(for: artworkURL)
        let configuration = try PersistenceStoreConfiguration.temporaryDisk()
        let files = try DownloadFileStore.temporaryRoot()
        let store = try PersistenceStore.open(configuration)
        let feed = FeedKey(rawValue: "Test Podcast")
        let key = EpisodeKey(rawValue: "episode", source: .guid)
        let path = files.finalRelativePath(feedKey: feed, episodeKey: key)
        try Data(count: 2000).write(to: files.absoluteURL(relativePath: path))
        try await store.makeDownloadRepository().upsertAsset(DownloadAssetSnapshot(
            feedKey: feed, episodeKey: key, title: "Test Episode", enclosureURL: "https://example.invalid/audio",
            relativePath: path, byteSize: 2000, isValid: true
        ))
        let app = ApplicationServices(
            cloudAccountsEnabled: false, configurationFactory: { configuration },
            downloadTransportFactory: { ScriptedDownloadTransport(script: .succeed(Data(count: 3000))) },
            fileStoreFactory: { files }
        )
        app.bootstrap()
        services = app
    }
}
