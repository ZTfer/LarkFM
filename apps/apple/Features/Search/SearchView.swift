import LarkFMCore
import LarkFMInfrastructure
import SwiftUI

struct SearchView: View {
    @Bindable var services: ApplicationServices
    let onOpen: (SearchHit) async -> Void
    let onClose: () -> Void
    let focusRevision: Int
    @State private var query = ""
    @State private var history: [String] = []
    @State private var selectedIndex: Int?
    @State private var selectedHitID: String?
    @FocusState private var searchFocused: Bool

    private var hits: [SearchHit] { services.searchService?.hits ?? [] }
    private var isShowingHistory: Bool { query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Search titles and descriptions", text: $query)
                    .textFieldStyle(.plain)
                    .focused($searchFocused)
                    .onKeyPress(.upArrow) { moveSelection(by: -1) }
                    .onKeyPress(.downArrow) { moveSelection(by: 1) }
                    .onKeyPress(.escape) {
                        onClose()
                        return .handled
                    }
                    .onChange(of: query) { _, value in
                        selectedIndex = nil
                        selectedHitID = nil
                        services.searchService?.updateQuery(value)
                    }
                    .onSubmit { activateSelection() }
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

            if isShowingHistory {
                historyList
            } else if services.searchService?.isSearching == true && hits.isEmpty {
                ProgressView("Searching…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if hits.isEmpty, let error = services.searchService?.errorMessage {
                VStack(spacing: 8) {
                    Text(error).foregroundStyle(.secondary)
                    Button("Retry") { services.searchService?.updateQuery(query) }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if hits.isEmpty {
                ContentUnavailableView(
                    "No Results",
                    systemImage: "magnifyingglass",
                    description: Text("Try a different search term.")
                )
            } else {
                ScrollViewReader { scroll in
                    List {
                        if let error = services.searchService?.errorMessage {
                            Text(error).foregroundStyle(.secondary)
                        }
                        ForEach(SearchHit.Kind.allCases, id: \.self) { kind in
                            let group = services.searchService?.results(for: kind) ?? []
                            if !group.isEmpty {
                                Section(kind == .podcast ? "Podcasts" : "Episodes") {
                                    ForEach(group) { hit in searchResult(hit) }
                                    if services.searchService?.hasMore(kind) == true {
                                        Button(kind == .podcast ? "Load More Podcasts" : "Load More Episodes") {
                                            services.searchService?.loadMore(kind)
                                        }
                                        .disabled(services.searchService?.loadingPages.contains(kind) == true)
                                    }
                                }
                            }
                        }
                    }
                    .onChange(of: selectedHitID) { _, id in
                        if let id { scroll.scrollTo(id) }
                    }
                }
            }
        }
        .onAppear {
            services.searchService?.updateQuery(query)
            history = SearchHistoryStore.list(defaults: services.searchHistoryDefaults)
            searchFocused = true
        }
        .onChange(of: focusRevision) { searchFocused = true }
        .onChange(of: services.libraryRevision) {
            selectedHitID = nil
            if !isShowingHistory { services.searchService?.updateQuery(query) }
        }
        #if os(macOS)
        .onExitCommand(perform: onClose)
        #endif
    }

    private func searchResult(_ hit: SearchHit) -> some View {
        HStack {
            Button {
                activate(hit)
            } label: {
                Text(hit.title)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if let key = hit.episodeKey {
                let id = "\(hit.feedKey.rawValue)|\(key.rawValue)"
                EpisodeDownloadIndicator(coordinator: services.downloadCoordinator, id: id)
                Button("Play") {
                    commitHistory()
                    Task { await play(hit) }
                }
                .buttonStyle(.borderless)
            }
        }
        .id(hit.id)
        .listRowBackground(hit.id == selectedHitID ? Color.accentColor.opacity(0.16) : Color.clear)
        .contextMenu {
            if hit.kind == .episode {
                CopyEpisodeLinkButton(link: hit.episodeLink)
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

    private func moveSelection(by delta: Int) -> KeyPress.Result {
        if isShowingHistory {
            guard !history.isEmpty else { return .ignored }
            let initial = delta > 0 ? -1 : history.count
            selectedIndex = min(max((selectedIndex ?? initial) + delta, 0), history.count - 1)
        } else {
            let current = hits
            guard !current.isEmpty else { return .ignored }
            let index = current.firstIndex { $0.id == selectedHitID }
            let initial = delta > 0 ? -1 : current.count
            selectedHitID = current[min(max((index ?? initial) + delta, 0), current.count - 1)].id
        }
        return .handled
    }

    private func activateSelection() {
        if isShowingHistory {
            if let selectedIndex, history.indices.contains(selectedIndex) {
                query = history[selectedIndex]
            }
        } else if let hit = hits.first(where: { $0.id == selectedHitID }) ?? hits.first {
            activate(hit)
        } else {
            commitHistory()
        }
    }

    private func activate(_ hit: SearchHit) {
        commitHistory()
        Task { await onOpen(hit) }
    }

    @ViewBuilder
    private var historyList: some View {
        if history.isEmpty {
            ContentUnavailableView(
                "Search Library",
                systemImage: "magnifyingglass",
                description: Text("Search podcasts and episodes in your library.")
            )
        } else {
            List {
                Section {
                    ForEach(Array(history.enumerated()), id: \.element) { index, item in
                        Button {
                            query = item
                            services.searchService?.updateQuery(item)
                        } label: {
                            Label(item, systemImage: "clock")
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(index == selectedIndex ? Color.accentColor.opacity(0.16) : Color.clear)
                        .swipeActions {
                            Button(role: .destructive) {
                                SearchHistoryStore.remove(item, defaults: services.searchHistoryDefaults)
                                history = SearchHistoryStore.list(defaults: services.searchHistoryDefaults)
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
                            SearchHistoryStore.clear(defaults: services.searchHistoryDefaults)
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
        SearchHistoryStore.record(trimmed, defaults: services.searchHistoryDefaults)
        history = SearchHistoryStore.list(defaults: services.searchHistoryDefaults)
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
