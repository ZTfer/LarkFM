import LarkFMCore
import LarkFMInfrastructure
import SwiftUI

struct SearchView: View {
    @Bindable var services: ApplicationServices
    @State private var query = ""
    @State private var history = SearchHistoryStore.list()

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
                    .onSubmit { commitHistory() }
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

            let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
            let hits = services.searchService?.hits ?? []
            if trimmed.isEmpty {
                historyList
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
                                commitHistory()
                                Task { await play(hit) }
                            }
                            .buttonStyle(.borderless)
                            Button("Download") {
                                commitHistory()
                                Task { await download(hit) }
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { commitHistory() }
                    .contextMenu {
                        if hit.kind == .episode {
                            Button("Play Next") {
                                commitHistory()
                                Task { await enqueue(hit, next: true) }
                            }
                            Button("Add to End") {
                                commitHistory()
                                Task { await enqueue(hit, next: false) }
                            }
                            Button("Download") {
                                commitHistory()
                                Task { await download(hit) }
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Search")
    }

    @ViewBuilder
    private var historyList: some View {
        if history.isEmpty {
            ContentUnavailableView(
                "Search Library",
                systemImage: "magnifyingglass",
                description: Text("Match podcast and episode titles stored locally.")
            )
        } else {
            List {
                Section {
                    ForEach(history, id: \.self) { item in
                        Button {
                            query = item
                            services.searchService?.updateQuery(item)
                        } label: {
                            Label(item, systemImage: "clock")
                        }
                        .buttonStyle(.plain)
                        .swipeActions {
                            Button(role: .destructive) {
                                SearchHistoryStore.remove(item)
                                history = SearchHistoryStore.list()
                            } label: {
                                Text("Delete")
                            }
                        }
                    }
                } header: {
                    HStack {
                        Text("Recent")
                        Spacer()
                        Button("Clear") {
                            SearchHistoryStore.clear()
                            history = []
                        }
                        .buttonStyle(.borderless)
                        .font(.caption)
                    }
                }
            }
        }
    }

    private func commitHistory() {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        SearchHistoryStore.record(trimmed)
        history = SearchHistoryStore.list()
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
