import LarkFMCore
import LarkFMInfrastructure
import SwiftUI

struct SearchView: View {
    @Bindable var services: ApplicationServices
    @State private var query = ""

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Search titles", text: $query)
                    .textFieldStyle(.plain)
                    .onChange(of: query) { _, value in
                        services.searchService?.updateQuery(value)
                    }
                if !query.isEmpty {
                    Button {
                        query = ""
                        services.searchService?.updateQuery("")
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                }
            }
            .padding(12)

            Divider()

            let hits = services.searchService?.hits ?? []
            if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                ContentUnavailableView(
                    "Search Library",
                    systemImage: "magnifyingglass",
                    description: Text("Match podcast and episode titles stored locally.")
                )
            } else if services.searchService?.isSearching == true && hits.isEmpty {
                ProgressView("Searching…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if hits.isEmpty {
                ContentUnavailableView(
                    "No Results",
                    systemImage: "magnifyingglass",
                    description: Text("Try another title fragment.")
                )
            } else {
                List(hits) { hit in
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(hit.title)
                            Text(hit.kind == .podcast ? "Podcast" : "Episode")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if hit.kind == .episode {
                            Button("Play") {
                                Task { await play(hit) }
                            }
                            .buttonStyle(.borderless)
                            Button("Download") {
                                Task { await download(hit) }
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                    .contextMenu {
                        if hit.kind == .episode {
                            Button("Play Next") {
                                Task { await enqueue(hit, next: true) }
                            }
                            Button("Add to End") {
                                Task { await enqueue(hit, next: false) }
                            }
                            Button("Download") {
                                Task { await download(hit) }
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Search")
    }

    private func play(_ hit: SearchHit) async {
        guard let episodeKey = hit.episodeKey else { return }
        let episode = EpisodeSnapshot(
            feedKey: hit.feedKey,
            episodeKey: episodeKey,
            title: hit.title,
            durationMs: hit.durationMs,
            enclosureURL: hit.enclosureURL
        )
        await services.playEpisode(episode)
    }

    private func download(_ hit: SearchHit) async {
        guard let episodeKey = hit.episodeKey else { return }
        await services.download(
            EpisodeSnapshot(
                feedKey: hit.feedKey,
                episodeKey: episodeKey,
                title: hit.title,
                durationMs: hit.durationMs,
                enclosureURL: hit.enclosureURL
            )
        )
    }

    private func enqueue(_ hit: SearchHit, next: Bool) async {
        guard let episodeKey = hit.episodeKey else { return }
        let episode = EpisodeSnapshot(
            feedKey: hit.feedKey,
            episodeKey: episodeKey,
            title: hit.title,
            durationMs: hit.durationMs,
            enclosureURL: hit.enclosureURL
        )
        if next {
            await services.playNext(episode)
        } else {
            await services.addToEnd(episode)
        }
    }
}
