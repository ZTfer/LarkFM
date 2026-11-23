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

    func toggleSearch() {
        detailEpisode = nil
        showingSearch.toggle()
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
