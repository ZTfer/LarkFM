import LarkFMCore
import LarkFMInfrastructure
import Observation

@MainActor
@Observable
final class RootShellViewModel {
    let library: LibraryModel
    var showingAddFeed = false
    var clearHistoryConfirm = false
    private(set) var showingSearch = false
    private(set) var searchFocusRevision = 0
    private var selectionBeforeSearch: LibrarySidebarSelection?
    private var episodeBeforeSearch: EpisodeSnapshot?
    private(set) var detailEpisode: EpisodeSnapshot?

    init(services: ApplicationServices) {
        library = LibraryModel(services: services)
    }

    var sidebarSelection: LibrarySidebarSelection? {
        if case .subscription = library.selection { return .library }
        return library.selection
    }

    var showsHistoryActions: Bool {
        library.selection == .history && detailEpisode == nil && !showingSearch
    }

    func select(_ destination: LibrarySidebarSelection) {
        detailEpisode = nil
        showingSearch = false
        library.selection = destination
    }

    func showAddPodcast() {
        showingAddFeed = true
    }

    func openSearch() {
        searchFocusRevision += 1
        guard !showingSearch else { return }
        selectionBeforeSearch = library.selection
        episodeBeforeSearch = detailEpisode
        detailEpisode = nil
        showingSearch = true
    }

    func closeSearch() {
        showingSearch = false
        if library.selection == .search {
            library.selection = selectionBeforeSearch ?? .queue
        }
        detailEpisode = episodeBeforeSearch
        episodeBeforeSearch = nil
        selectionBeforeSearch = nil
    }

    func presentEpisode(_ episode: EpisodeSnapshot) {
        showingSearch = false
        detailEpisode = episode
    }

    func dismissEpisode() {
        detailEpisode = nil
    }

    func openPodcast(_ feedKey: FeedKey) async {
        detailEpisode = nil
        showingSearch = false
        await library.selectSubscription(feedKey: feedKey)
    }
}
