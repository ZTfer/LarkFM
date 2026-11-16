import Foundation
import LarkFMCore
import Observation

@MainActor
@Observable
public final class LocalSearchService {
    public private(set) var query: String = ""
    public private(set) var hits: [SearchHit] = []
    public private(set) var isSearching = false
    public private(set) var generation: UInt64 = 0

    private let repositoryProvider: () -> (any SubscriptionRepository)?

    public init(repositoryProvider: @escaping () -> (any SubscriptionRepository)?) {
        self.repositoryProvider = repositoryProvider
    }

    public func updateQuery(_ raw: String) {
        query = raw
        generation &+= 1
        let request = SearchRequest(rawQuery: raw, generation: generation)
        let captured = generation
        isSearching = !request.normalizedQuery.isEmpty
        if request.normalizedQuery.isEmpty {
            hits = []
            isSearching = false
            return
        }
        Task { await self.perform(request, expectedGeneration: captured) }
    }

    private func perform(_ request: SearchRequest, expectedGeneration: UInt64) async {
        guard let repository = repositoryProvider() else {
            if generation == expectedGeneration {
                hits = []
                isSearching = false
            }
            return
        }
        do {
            let results = try await repository.searchTitles(
                query: request.normalizedQuery,
                limit: request.limit
            )
            guard generation == expectedGeneration else { return }
            hits = results
            isSearching = false
        } catch {
            guard generation == expectedGeneration else { return }
            hits = []
            isSearching = false
        }
    }
}
