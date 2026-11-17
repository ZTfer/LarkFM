import LarkFMCore
import LarkFMInfrastructure
import SwiftUI

@MainActor
@Observable
final class DirectorySearchModel {
    var query = ""
    var hits: [DirectorySearchHit] = []
    var isSearching = false
    var errorMessage: String?
    var subscribingID: String?

    private let client: any PodcastDirectorySearching
    private let services: ApplicationServices

    init(
        services: ApplicationServices,
        client: any PodcastDirectorySearching = ITunesPodcastSearchClient()
    ) {
        self.services = services
        self.client = client
    }

    func search() async {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else {
            hits = []
            return
        }
        isSearching = true
        errorMessage = nil
        defer { isSearching = false }
        do {
            let country = Locale.current.region?.identifier ?? "US"
            hits = try await client.search(term: term, limit: 25, country: country)
        } catch {
            hits = []
            errorMessage = UserFacingText.error(error)
        }
    }

    func subscribe(_ hit: DirectorySearchHit) async {
        guard let feedURL = hit.feedURL, hit.canSubscribe,
              let repository = services.subscriptionRepository else { return }
        subscribingID = hit.id
        defer { subscribingID = nil }
        do {
            let preview = try await FeedPreviewService(
                fetcher: URLSessionFeedFetcher(),
                repository: repository
            ).preview(rawURL: feedURL)
            _ = try await repository.confirmSubscribe(feedURL: preview.feedURL, parsed: preview.parsed)
            services.libraryRevision &+= 1
        } catch {
            errorMessage = UserFacingText.error(error)
        }
    }
}

struct DirectorySearchView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var model: DirectorySearchModel

    init(services: ApplicationServices) {
        _model = State(initialValue: DirectorySearchModel(services: services))
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack {
                    TextField("Search Podcasts", text: $model.query)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { Task { await model.search() } }
                    Button("Search") { Task { await model.search() } }
                        .keyboardShortcut(.defaultAction)
                        .disabled(model.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .padding()

                if let error = model.errorMessage {
                    Text(error).foregroundStyle(.red).padding(.horizontal)
                }

                if model.isSearching {
                    ProgressView("Searching…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if model.hits.isEmpty {
                    ContentUnavailableView(
                        "Directory Search",
                        systemImage: "globe",
                        description: Text("Find podcasts via the Apple Podcasts catalog, then subscribe by feed URL.")
                    )
                } else {
                    List(model.hits) { hit in
                        HStack(spacing: 12) {
                            PodcastArtworkView(urlString: hit.artworkURL, size: 48)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(hit.title)
                                if let author = hit.author {
                                    Text(author).font(.caption).foregroundStyle(.secondary)
                                }
                                if !hit.canSubscribe {
                                    Text("No feed URL")
                                        .font(.caption2)
                                        .foregroundStyle(.orange)
                                }
                            }
                            Spacer()
                            if model.subscribingID == hit.id {
                                ProgressView()
                            } else {
                                Button("Subscribe") {
                                    Task { await model.subscribe(hit) }
                                }
                                .disabled(!hit.canSubscribe)
                                .accessibilityLabel(Text("Subscribe"))
                            }
                        }
                    }
                }
            }
            .navigationTitle("Directory Search")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
        .frame(minWidth: 520, minHeight: 480)
    }
}
