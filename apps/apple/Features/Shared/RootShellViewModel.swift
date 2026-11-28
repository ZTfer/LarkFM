import LarkFMCore
import LarkFMInfrastructure
import Observation

@MainActor
@Observable
final class RootShellViewModel {
    let library: LibraryModel
    let searchService: LocalSearchService
    var showingAddFeed = false
    var clearHistoryConfirm = false
    private(set) var showingSearch = false
    private(set) var searchFocusRevision = 0
    var searchQuery = ""
    var searchSelectedHitID: String?
    private(set) var episodeHasSearchParent = false
    private(set) var podcastHasSearchParent = false
    private var selectionBeforeSearch: LibrarySidebarSelection?
    private var episodeBeforeSearch: EpisodeSnapshot?
    private(set) var detailEpisode: EpisodeSnapshot?
    private(set) var detailProgress: EpisodeStateSnapshot?

    init(services: ApplicationServices) {
        library = LibraryModel(services: services)
        searchService = LocalSearchService { [weak services] in services?.subscriptionRepository }
        #if os(macOS)
        library.selection = .continueListening
        #endif
    }

    var sidebarSelection: LibrarySidebarSelection? {
        if case .subscription = library.selection { return .library }
        if library.selection == .latestEpisodes { return .library }
        return library.selection
    }

    var showsHistoryActions: Bool {
        library.selection == .history && detailEpisode == nil && !showingSearch
    }

    func select(_ destination: LibrarySidebarSelection) {
        detailEpisode = nil
        showingSearch = false
        clearSearchContext()
        library.selection = destination
    }

    func showAddPodcast() {
        showingAddFeed = true
    }

    func openSearch() {
        searchFocusRevision += 1
        guard !showingSearch else { return }
        if !episodeHasSearchParent, !podcastHasSearchParent {
            selectionBeforeSearch = library.selection
            episodeBeforeSearch = detailEpisode
        }
        episodeHasSearchParent = false
        podcastHasSearchParent = false
        detailEpisode = nil
        showingSearch = true
    }

    func closeSearch() async {
        let previousSelection = selectionBeforeSearch
        detailEpisode = episodeBeforeSearch
        showingSearch = false
        clearSearchContext()
        if case .subscription(let raw) = previousSelection, library.selection != previousSelection {
            await library.selectSubscription(feedKey: FeedKey(rawValue: raw))
        } else if let previousSelection {
            library.selection = previousSelection
        }
    }

    func presentEpisode(_ episode: EpisodeSnapshot) {
        detailProgress = nil
        episodeHasSearchParent = showingSearch
        showingSearch = false
        detailEpisode = episode
    }

    func updateDetailProgress(using services: ApplicationServices) async {
        guard let episode = detailEpisode else { return }
        let state = try? await services.episodeStateRepository?.fetchState(
            feedKey: episode.feedKey, episodeKey: episode.episodeKey
        )
        guard detailEpisode?.compositeKey == episode.compositeKey, !Task.isCancelled else { return }
        detailProgress = state
    }

    func dismissEpisode() {
        detailEpisode = nil
        if episodeHasSearchParent { returnToSearch() }
    }

    func openPodcast(_ feedKey: FeedKey) async {
        if showingSearch || episodeHasSearchParent { podcastHasSearchParent = true }
        episodeHasSearchParent = false
        detailEpisode = nil
        showingSearch = false
        await library.selectSubscription(feedKey: feedKey)
    }

    func returnToSearch() {
        detailEpisode = nil
        episodeHasSearchParent = false
        podcastHasSearchParent = false
        showingSearch = true
        searchFocusRevision += 1
    }

    private func clearSearchContext() {
        if !searchQuery.isEmpty { searchService.updateQuery("") }
        searchQuery = ""
        searchSelectedHitID = nil
        selectionBeforeSearch = nil
        episodeBeforeSearch = nil
        episodeHasSearchParent = false
        podcastHasSearchParent = false
    }
}
