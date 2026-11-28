import Foundation
import Testing
@testable import LarkFMCore
@testable import LarkFMInfrastructure

@Suite(.serialized)
struct HTTPAuthAndSyncRemoteTests {
    private func configuredConfig() -> SupabaseConfig {
        SupabaseConfig(url: "https://example.supabase.co", anonKey: "anon-test-key")
    }

    @Test func expiredSessionUsesSingleRefreshAndSavesRotatedCredentials() async throws {
        TestURLProtocol.reset()
        try TestURLProtocol.enqueue(.json(200, object: [
            "access_token": "fresh", "refresh_token": "rotated", "expires_in": 3600,
            "user": ["id": "u", "email": "u@example.test"],
        ]))
        let store = InMemoryAuthSessionStore()
        try store.save(AuthSession(
            userID: "u", email: "u@example.test", accessToken: "old",
            refreshToken: "old-refresh", expiresAt: .distantPast
        ))
        let client = HTTPAuthClient(config: configuredConfig(), store: store, urlSession: TestURLProtocol.makeSession())
        _ = try await client.restore()
        async let first = client.validSession()
        async let second = client.validSession()
        let sessions = try await [first, second]
        #expect(sessions.allSatisfy { $0?.accessToken == "fresh" })
        #expect(try store.load()?.refreshToken == "rotated")
        #expect(TestURLProtocol.recordedRequests().count == 1)
        #expect(TestURLProtocol.recordedRequests().first?.url?.query == "grant_type=refresh_token")
    }

    @Test func inMemoryAuthStoreRoundTripAndClear() throws {
        let store = InMemoryAuthSessionStore()
        let sess = AuthSession(userID: "u1", email: "a@b.c", accessToken: "tok", refreshToken: "r")
        try store.save(sess)
        #expect(try store.load()?.userID == "u1")
        try store.clear()
        #expect(try store.load() == nil)
    }

    @Test func httpAuthClientSignInPersistsSession() async throws {
        TestURLProtocol.reset()
        try TestURLProtocol.enqueue(.json(200, object: [
            "access_token": "access-1",
            "refresh_token": "refresh-1",
            "expires_in": 3600,
            "user": ["id": "uid-1", "email": "user@test.com"],
        ]))
        let store = InMemoryAuthSessionStore()
        let client = HTTPAuthClient(
            config: configuredConfig(),
            store: store,
            urlSession: TestURLProtocol.makeSession()
        )
        let sess = try await client.signInEmail(email: "user@test.com", password: "secret")
        #expect(sess.userID == "uid-1")
        #expect(sess.accessToken == "access-1")
        #expect(try store.load()?.accessToken == "access-1")

        let requests = TestURLProtocol.recordedRequests()
        #expect(requests.count == 1)
        let first = try #require(requests.first)
        #expect(first.url?.absoluteString.contains("/auth/v1/token") == true)
        #expect(first.value(forHTTPHeaderField: "apikey") == "anon-test-key")
    }

    @Test func httpAuthClientRejectsHTTPErrorAndNotConfigured() async throws {
        TestURLProtocol.reset()
        try TestURLProtocol.enqueue(.json(401, object: ["error": "bad"]))
        let client = HTTPAuthClient(
            config: configuredConfig(),
            store: InMemoryAuthSessionStore(),
            urlSession: TestURLProtocol.makeSession()
        )
        await #expect(throws: SyncAuthError.self) {
            _ = try await client.signInEmail(email: "a@b.c", password: "x")
        }

        let blank = HTTPAuthClient(
            config: SupabaseConfig(url: "", anonKey: ""),
            store: InMemoryAuthSessionStore(),
            urlSession: TestURLProtocol.makeSession()
        )
        await #expect(throws: SyncAuthError.notConfigured) {
            _ = try await blank.signInEmail(email: "a@b.c", password: "x")
        }
    }

    @Test func httpAuthRestoreAndSignOutClearStore() async throws {
        let store = InMemoryAuthSessionStore()
        try store.save(AuthSession(userID: "u", email: "e", accessToken: "t"))
        let client = HTTPAuthClient(
            config: configuredConfig(),
            store: store,
            urlSession: TestURLProtocol.makeSession()
        )
        #expect(try await client.restore()?.userID == "u")
        try await client.signOut()
        #expect(client.session == nil)
        #expect(try store.load() == nil)
    }

    @Test func httpSyncRemoteFetchPodcastsBuildsQueryAndHeaders() async throws {
        TestURLProtocol.reset()
        try TestURLProtocol.enqueue(.json(200, object: [
            ["id": "1", "title": "P", "updated_at": "2025-01-01T00:00:00.000Z"],
        ]))
        let remote = HTTPSyncRemote(
            config: configuredConfig(),
            accessToken: { "user-token" },
            userID: { "user-1" },
            urlSession: TestURLProtocol.makeSession()
        )
        let since = Date(timeIntervalSince1970: 1_700_000_000)
        let rows = try await remote.fetchPodcasts(updatedAfter: since)
        #expect(rows.count == 1)
        #expect(rows[0]["id"] == "1")

        let req = try #require(TestURLProtocol.recordedRequests().first)
        #expect(req.url?.absoluteString.contains("/rest/v1/podcasts") == true)
        #expect(req.url?.absoluteString.contains("updated_at=gt.") == true)
        #expect(req.value(forHTTPHeaderField: "Authorization") == "Bearer user-token")
        #expect(req.value(forHTTPHeaderField: "apikey") == "anon-test-key")
    }

    @Test func httpSyncRemoteUpsertPodcastsSendsConflictPrefer() async throws {
        TestURLProtocol.reset()
        try TestURLProtocol.enqueue(.json(201, object: [
            ["id": "9", "itunes_id": "fk:abc"],
        ]))
        let remote = HTTPSyncRemote(
            config: configuredConfig(),
            accessToken: { "tok" },
            userID: { "user-1" },
            urlSession: TestURLProtocol.makeSession()
        )
        let results = try await remote.upsertPodcasts([
            ["itunes_id": "fk:abc", "title": "T", "rss_urls": "[\"https://x/feed\"]"],
        ])
        #expect(results.first?["id"] == "9")

        let req = try #require(TestURLProtocol.recordedRequests().first)
        #expect(req.httpMethod == "POST")
        #expect(req.url?.absoluteString.contains("on_conflict=itunes_id") == true)
        #expect(req.value(forHTTPHeaderField: "Prefer")?.contains("merge-duplicates") == true)
    }

    @Test func httpSyncRemoteRequiresToken() async throws {
        TestURLProtocol.reset()
        let remote = HTTPSyncRemote(
            config: configuredConfig(),
            accessToken: { nil },
            userID: { "user-1" },
            urlSession: TestURLProtocol.makeSession()
        )
        await #expect(throws: SyncAuthError.notConfigured) {
            _ = try await remote.fetchPodcasts(updatedAfter: nil)
        }
    }

    @Test func feedFetcherRejectsOversizedAndHTTPErrors() async throws {
        TestURLProtocol.reset()
        TestURLProtocol.enqueue(.data(200, body: Data(repeating: 0x61, count: 64)))
        let small = URLSessionFeedFetcher(
            configuration: FeedFetchConfiguration(maxResponseBytes: 16),
            session: TestURLProtocol.makeSession()
        )
        do {
            _ = try await small.fetchData(from: URL(string: "https://example.com/big.xml")!)
            Issue.record("Expected responseTooLarge")
        } catch let error as FeedFetchError {
            if case .responseTooLarge = error {
                // expected
            } else {
                Issue.record("Unexpected FeedFetchError \(error)")
            }
        }

        TestURLProtocol.reset()
        TestURLProtocol.enqueue(.data(404, body: Data("missing".utf8)))
        let client = URLSessionFeedFetcher(session: TestURLProtocol.makeSession())
        do {
            _ = try await client.fetchData(from: URL(string: "https://example.com/404.xml")!)
            Issue.record("Expected httpStatus")
        } catch let error as FeedFetchError {
            #expect(error == .httpStatus(404))
        }
    }

    @Test func feedFetcherRejectsTooManyRedirects() async throws {
        TestURLProtocol.reset()
        for i in 0..<3 {
            TestURLProtocol.enqueue(.data(
                302,
                body: Data(),
                headers: ["Location": "https://example.com/next-\(i).xml"]
            ))
        }
        let fetcher = URLSessionFeedFetcher(
            configuration: FeedFetchConfiguration(maxRedirects: 2),
            session: TestURLProtocol.makeSession()
        )
        do {
            _ = try await fetcher.fetchData(from: URL(string: "https://example.com/start.xml")!)
            Issue.record("Expected tooManyRedirects")
        } catch let error as FeedFetchError {
            #expect(error == .tooManyRedirects)
        }
    }

    @Test func httpAuthClientSignUpUsesSignupPath() async throws {
        TestURLProtocol.reset()
        try TestURLProtocol.enqueue(.json(200, object: [
            "access_token": "access-su",
            "refresh_token": "refresh-su",
            "expires_in": 60,
            "user": ["id": "uid-su", "email": "new@test.com"],
        ]))
        let client = HTTPAuthClient(
            config: configuredConfig(),
            store: InMemoryAuthSessionStore(),
            urlSession: TestURLProtocol.makeSession()
        )
        let sess = try await client.signUpEmail(email: "new@test.com", password: "pw")
        #expect(sess.userID == "uid-su")
        let req = try #require(TestURLProtocol.recordedRequests().first)
        #expect(req.url?.path == "/auth/v1/signup")
        try await client.signOut()
        #expect(client.session == nil)

        let fake = FakeAuthClient()
        _ = try await fake.signUpEmail(email: "a@b.c", password: "x")
        #expect(fake.session?.email == "a@b.c")
        try await fake.signOut()
        #expect(fake.session == nil)
    }

    @Test func httpSyncRemoteCoversRemainingTablesAndDeletes() async throws {
        TestURLProtocol.reset()
        let remote = makeRemote(userID: "user-1")
        let since = Date(timeIntervalSince1970: 1_700_000_000)
        let row = ["id": "1"]
        let returned = [["id": "row-1"]]

        #expect(try await remote.upsertEpisodes([]) == [])
        #expect(try await remote.upsertPodcasts([]) == [])

        TestURLProtocol.enqueue(.data(204, body: Data()))
        try await remote.ensureProfile(userID: "user-1", email: "a@b.c")

        try TestURLProtocol.enqueue(.json(200, object: [row]))
        #expect(try await remote.fetchEpisodes(updatedAfter: since).first?["id"] == "1")

        try TestURLProtocol.enqueue(.json(200, object: [row]))
        #expect(try await remote.fetchSubscriptions().count == 1)

        try TestURLProtocol.enqueue(.json(200, object: [row]))
        #expect(try await remote.fetchPlaybackHistory(updatedAfter: since).count == 1)

        try TestURLProtocol.enqueue(.json(200, object: [row]))
        #expect(try await remote.fetchFavorites(updatedAfter: since).count == 1)

        try TestURLProtocol.enqueue(.json(200, object: [row]))
        #expect(try await remote.fetchQueueItems().count == 1)

        try TestURLProtocol.enqueue(.json(201, object: returned))
        #expect(try await remote.upsertEpisodes([["guid": "g", "podcast_id": "p"]]).first?["id"] == "row-1")

        TestURLProtocol.enqueue(.data(204, body: Data()))
        try await remote.upsertSubscriptions([["podcast_id": "p"]])

        try TestURLProtocol.enqueue(.json(201, object: returned))
        #expect(try await remote.upsertPlaybackHistory([["episode_id": "e"]]).first?["id"] == "row-1")

        try TestURLProtocol.enqueue(.json(201, object: returned))
        #expect(try await remote.upsertFavorites([["episode_id": "e"]]).first?["id"] == "row-1")

        try TestURLProtocol.enqueue(.json(201, object: returned))
        #expect(try await remote.upsertQueueItems([["episode_id": "e"]]).first?["id"] == "row-1")

        TestURLProtocol.enqueue(.data(204, body: Data()))
        try await remote.deleteSubscription(id: "pod-1")
        TestURLProtocol.enqueue(.data(204, body: Data()))
        try await remote.deleteFavorite(id: "ep-1")
        TestURLProtocol.enqueue(.data(204, body: Data()))
        try await remote.deleteQueueItem(id: "ep-1")

        let requests = TestURLProtocol.recordedRequests()
        #expect(requests.count == 14)
        func url(_ index: Int) -> String {
            requests[index].url?.absoluteString ?? ""
        }
        #expect(url(0).contains("/rest/v1/profiles"))
        #expect(url(0).contains("on_conflict=id"))
        #expect(requests[0].value(forHTTPHeaderField: "Prefer")?.contains("return=minimal") == true)
        #expect(url(1).contains("/rest/v1/episodes"))
        #expect(url(1).contains("updated_at=gt."))
        #expect(url(2).contains("/rest/v1/user_podcast_subscriptions"))
        #expect(url(2).contains("user_id=eq.user-1"))
        #expect(url(3).contains("/rest/v1/playback_history"))
        #expect(url(3).contains("last_update_time=gt."))
        #expect(url(4).contains("/rest/v1/favorites"))
        #expect(url(4).contains("updated_at=") == false)
        #expect(url(5).contains("/rest/v1/queue_items"))
        #expect(url(6).contains("on_conflict=guid"))
        #expect(requests[6].httpMethod == "POST")
        #expect(url(7).contains("on_conflict=user_id"))
        #expect(bodyText(requests[7]).contains("user-1"))
        #expect(url(8).contains("/rest/v1/playback_history"))
        #expect(url(9).contains("/rest/v1/favorites"))
        #expect(url(10).contains("/rest/v1/queue_items"))
        #expect(requests[11].httpMethod == "DELETE")
        #expect(url(11).contains("podcast_id=eq.pod-1"))
        #expect(url(12).contains("episode_id=eq.ep-1"))
        #expect(requests[12].httpMethod == "DELETE")
        #expect(url(13).contains("/rest/v1/queue_items"))
        #expect(url(13).contains("episode_id=eq.ep-1"))

        let anonymous = makeRemote(userID: "")
        await #expect(throws: SyncAuthError.notConfigured) {
            _ = try await anonymous.fetchSubscriptions()
        }
        await #expect(throws: SyncAuthError.notConfigured) {
            try await anonymous.deleteFavorite(id: "ep-1")
        }
    }

    @Test func iTunesSearchBuildsQueryAndRejectsEmptyOrHTTPError() async throws {
        TestURLProtocol.reset()
        let client = ITunesPodcastSearchClient(session: TestURLProtocol.makeSession(), maxRetries: 0)
        await #expect(throws: DirectorySearchError.emptyTerm) {
            _ = try await client.search(term: "   ")
        }

        try TestURLProtocol.enqueue(.json(200, object: [
            "results": [
                [
                    "collectionName": "Swift Talk",
                    "feedUrl": "https://example.com/feed.xml",
                    "collectionId": 42,
                    "artistName": "Author",
                ],
                ["collectionName": "   "],
            ],
        ]))
        let hits = try await client.search(term: "swift", limit: 80, country: "CN")
        #expect(hits.count == 1)
        #expect(hits[0].title == "Swift Talk")
        #expect(hits[0].feedURL == "https://example.com/feed.xml")
        let req = try #require(TestURLProtocol.recordedRequests().first)
        let query = req.url?.absoluteString ?? ""
        #expect(query.contains("itunes.apple.com/search"))
        #expect(query.contains("media=podcast"))
        #expect(query.contains("country=CN"))
        #expect(query.contains("limit=50"))

        TestURLProtocol.reset()
        TestURLProtocol.enqueue(.data(500, body: Data("no".utf8)))
        await #expect(throws: DirectorySearchError.self) {
            _ = try await ITunesPodcastSearchClient(
                session: TestURLProtocol.makeSession(),
                maxRetries: 0
            ).search(term: "swift")
        }
    }

    private func makeRemote(userID: @escaping @Sendable () -> String?) -> HTTPSyncRemote {
        HTTPSyncRemote(
            config: configuredConfig(),
            accessToken: { "tok" },
            userID: userID,
            urlSession: TestURLProtocol.makeSession()
        )
    }

    private func makeRemote(userID: String) -> HTTPSyncRemote {
        makeRemote(userID: { userID })
    }

    private func bodyText(_ request: URLRequest) -> String {
        if let body = request.httpBody, let text = String(data: body, encoding: .utf8) {
            return text
        }
        return ""
    }
}

