import Foundation
import LarkFMCore
import Observation

@MainActor
@Observable
public final class LocalSearchService {
    public private(set) var query: String = ""
    public private(set) var isSearching = false
    public private(set) var generation: UInt64 = 0
    public private(set) var loadingPages: Set<SearchHit.Kind> = []
    public private(set) var errorMessage: String?

    private var pages: [SearchHit.Kind: SearchPage] = [:]
    private var searchTask: Task<Void, Never>?
    private var pageTasks: [SearchHit.Kind: Task<Void, Never>] = [:]
    private let repositoryProvider: () -> (any SubscriptionRepository)?

    public var hits: [SearchHit] { SearchHit.Kind.allCases.flatMap { results(for: $0) } }

    public init(repositoryProvider: @escaping () -> (any SubscriptionRepository)?) {
        self.repositoryProvider = repositoryProvider
    }

    public func results(for kind: SearchHit.Kind) -> [SearchHit] { pages[kind]?.hits ?? [] }

    public func hasMore(_ kind: SearchHit.Kind) -> Bool { pages[kind]?.nextOffset != nil }

    public func updateQuery(_ raw: String) {
        searchTask?.cancel()
        for task in pageTasks.values { task.cancel() }
        pageTasks = [:]
        loadingPages = []
        query = raw
        pages = [:]
        errorMessage = nil
        generation &+= 1
        let request = SearchRequest(rawQuery: raw, generation: generation)
        isSearching = !request.normalizedQuery.isEmpty
        guard isSearching, let repository = repositoryProvider() else {
            isSearching = false
            return
        }
        searchTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(160))
                async let podcasts = repository.searchPage(
                    query: request.normalizedQuery, kind: .podcast, limit: request.limit, offset: 0
                )
                async let episodes = repository.searchPage(
                    query: request.normalizedQuery, kind: .episode, limit: request.limit, offset: 0
                )
                let initial = try await [SearchHit.Kind.podcast: podcasts, .episode: episodes]
                guard let self, self.generation == request.generation, !Task.isCancelled else { return }
                self.pages = initial
                self.isSearching = false
            } catch {
                guard let self, self.generation == request.generation, !Task.isCancelled else { return }
                self.errorMessage = error.localizedDescription
                self.isSearching = false
            }
        }
    }

    public func loadMore(_ kind: SearchHit.Kind) {
        guard let offset = pages[kind]?.nextOffset, !loadingPages.contains(kind),
              let repository = repositoryProvider() else { return }
        let request = SearchRequest(rawQuery: query, generation: generation)
        loadingPages.insert(kind)
        errorMessage = nil
        pageTasks[kind] = Task { [weak self] in
            defer {
                if let self, self.generation == request.generation {
                    self.loadingPages.remove(kind)
                    self.pageTasks[kind] = nil
                }
            }
            do {
                let page = try await repository.searchPage(
                    query: request.normalizedQuery, kind: kind, limit: request.limit, offset: offset
                )
                guard let self, self.generation == request.generation, !Task.isCancelled else { return }
                let previous = self.results(for: kind)
                let known = Set(previous.map(\.id))
                self.pages[kind] = SearchPage(
                    hits: previous + page.hits.filter { !known.contains($0.id) },
                    nextOffset: page.nextOffset
                )
            } catch {
                guard let self, self.generation == request.generation, !Task.isCancelled else { return }
                self.errorMessage = error.localizedDescription
            }
        }
    }
}
