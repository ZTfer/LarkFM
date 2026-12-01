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
        #expect(req.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?
            .queryItems?.first { $0.name == "on_conflict" }?.value == "owner_id,itunes_id")
        #expect(bodyText(req).contains("user-1"))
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

    @Test func snapshotRemapsPendingDeletesAndRejectsAnIncompleteResponse() async throws {
        TestURLProtocol.reset()
        let auth = FakeAuthClient()
        let session = try await auth.signInEmail(email: "a@b.c", password: "x")
        let store = InMemorySyncStore()
        try await store.recordTombstone(kind: .favorite, cloudID: "old-episode", userID: session.userID)
        try await store.saveLastPushedSubscriptionIDs(["old-podcast"], userID: session.userID)
        let engine = SyncEngine(auth: auth, remote: makeRemote(userID: session.userID), store: store)

        TestURLProtocol.enqueue(.data(204, body: Data()))
        try TestURLProtocol.enqueue(.json(200, object: [
            "snapshot_at": "2026-12-01T12:00:00Z",
            "podcasts": [["id": "new-podcast", "legacy_id": "old-podcast"]],
            "episodes": [["id": "new-episode", "legacy_id": "old-episode"]],
            "subscriptions": [],
            "history": [],
            "favorites": [["episode_id": "new-episode"]],
            "queue": [],
        ]))
        TestURLProtocol.enqueue(.data(204, body: Data()))
        #expect(await engine.sync().status == .success)
        let capturedAt = SyncCloudCodec.parseDate("2026-12-01T12:00:00Z")
        #expect(await engine.lastSyncTime() == capturedAt)
        #expect(try await store.pendingTombstones(kind: .favorite, userID: session.userID).isEmpty)
        #expect(try await store.lastPushedSubscriptionIDs(userID: session.userID) == ["new-podcast"])
        let initialRequests = TestURLProtocol.recordedRequests()
        #expect(initialRequests.map { $0.url?.path } ==
                ["/rest/v1/profiles", "/rest/v1/rpc/native_sync_snapshot", "/rest/v1/favorites"])
        #expect(initialRequests.last?.url?.query?.contains("episode_id=eq.new-episode") == true)

        TestURLProtocol.enqueue(.data(204, body: Data()))
        try TestURLProtocol.enqueue(.json(200, object: ["snapshot_at": "2026-12-01T12:05:00Z"]))
        let failed = await engine.sync()
        #expect(failed.status == .pullFailed)
        #expect(!failed.pushStarted)
        #expect(await engine.lastSyncTime() == capturedAt)
        let lastRequest = try #require(TestURLProtocol.recordedRequests().last)
        #expect(bodyText(lastRequest).contains("2026-12-01T11:58:00"))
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

    @Test func feedFetcherRetriesTransientErrorsAndStopsAtTheLimit() async throws {
        let url = URL(string: "https://example.com/feed.xml")!
        let fetcher = URLSessionFeedFetcher(
            configuration: FeedFetchConfiguration(retryDelays: [0, 0]),
            session: TestURLProtocol.makeSession()
        )
        TestURLProtocol.reset()
        TestURLProtocol.enqueue(.init(statusCode: 0, headers: [:], body: Data(), error: URLError(.networkConnectionLost)))
        TestURLProtocol.enqueue(.data(503, body: Data()))
        TestURLProtocol.enqueue(.data(200, body: Data("feed".utf8)))
        #expect(try await fetcher.fetchData(from: url).0 == Data("feed".utf8))
        #expect(TestURLProtocol.recordedRequests().count == 3)

        TestURLProtocol.reset()
        for _ in 0..<3 { TestURLProtocol.enqueue(.data(502, body: Data())) }
        await #expect(throws: FeedFetchError.httpStatus(502)) { try await fetcher.fetchData(from: url) }
        #expect(TestURLProtocol.recordedRequests().count == 3)

        TestURLProtocol.reset()
        TestURLProtocol.enqueue(.data(502, body: Data()))
        await #expect(throws: FeedFetchError.httpStatus(502)) {
            try await fetcher.fetchRefresh(from: url, conditional: nil, mode: .scheduled)
        }
        #expect(TestURLProtocol.recordedRequests().count == 1)
    }

    @Test func feedFetcherHonorsRetryAfterWithinTheTotalBudget() async throws {
        let now = Date(timeIntervalSince1970: 784_111_767)
        #expect(URLSessionFeedFetcher.retryAfterDate(" 45 ", now: now) == now.addingTimeInterval(45))
        #expect(URLSessionFeedFetcher.retryAfterDate("Sun, 06 Nov 1994 08:50:00 GMT", now: now)
                == Date(timeIntervalSince1970: 784_111_800))
        #expect(URLSessionFeedFetcher.retryAfterDate("later", now: now) == nil)

        TestURLProtocol.reset()
        TestURLProtocol.enqueue(.data(429, body: Data(), headers: ["Retry-After": "120"]))
        let url = URL(string: "https://example.com/feed.xml")!
        let fetcher = URLSessionFeedFetcher(session: TestURLProtocol.makeSession())
        do {
            _ = try await fetcher.fetchData(from: url)
            Issue.record("Expected a server retry date")
        } catch let error as FeedFetchError {
            #expect(try #require(error.retryAt).timeIntervalSinceNow > 115)
        }
        #expect(TestURLProtocol.recordedRequests().count == 1)

        TestURLProtocol.reset()
        TestURLProtocol.enqueue(.data(503, body: Data(), headers: ["Retry-After": "0"]))
        TestURLProtocol.enqueue(.data(200, body: Data("feed".utf8)))
        #expect(try await fetcher.fetchData(from: url).0 == Data("feed".utf8))
        #expect(TestURLProtocol.recordedRequests().count == 2)
    }

    @Test func feedFetcherCancelsDuringRetryWait() async throws {
        TestURLProtocol.reset()
        TestURLProtocol.enqueue(.data(503, body: Data(), headers: ["Retry-After": "30"]))
        let url = URL(string: "https://example.com/feed.xml")!
        let fetcher = URLSessionFeedFetcher(session: TestURLProtocol.makeSession())
        let task = Task { try await fetcher.fetchData(from: url) }
        for _ in 0..<100 where TestURLProtocol.recordedRequests().isEmpty {
            try await Task.sleep(for: .milliseconds(5))
        }
        try await Task.sleep(for: .milliseconds(50))
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(TestURLProtocol.recordedRequests().count == 1)
    }

    @Test func feedFetcherCancelsInFlightWorkOnUserCancellationAndDeadline() async throws {
        let url = URL(string: "https://example.com/feed.xml")!
        let stalled = TestURLProtocol.Stub(statusCode: 0, headers: [:], body: Data(), error: nil, stall: true)

        TestURLProtocol.reset()
        TestURLProtocol.enqueue(stalled)
        let fetcher = URLSessionFeedFetcher(session: TestURLProtocol.makeSession())
        let task = Task { try await fetcher.fetchData(from: url) }
        for _ in 0..<100 where TestURLProtocol.recordedRequests().isEmpty {
            try await Task.sleep(for: .milliseconds(5))
        }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        for _ in 0..<100 where TestURLProtocol.stopCount() == 0 {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(TestURLProtocol.stopCount() == 1)

        TestURLProtocol.reset()
        TestURLProtocol.enqueue(stalled)
        let limited = URLSessionFeedFetcher(
            configuration: FeedFetchConfiguration(totalTimeout: 0.25),
            session: TestURLProtocol.makeSession()
        )
        await #expect(throws: FeedFetchError.deadlineExceeded) { try await limited.fetchData(from: url) }
        #expect(TestURLProtocol.recordedRequests().count == 1)
    }

    @Test func feedFetcherScopesValidatorsToMatchingRedirectHop() async throws {
        let start = URL(string: "https://example.com/start")!
        let final = URL(string: "https://other.example.com/feed")!
        let fetcher = URLSessionFeedFetcher(session: TestURLProtocol.makeSession())
        let validators = FeedHTTPValidators(etag: "old", lastModified: "Sun, 06 Nov 1994 08:50:00 GMT")

        for resource in [start, final] {
            TestURLProtocol.reset()
            TestURLProtocol.enqueue(.data(302, body: Data(), headers: ["Location": final.absoluteString]))
            TestURLProtocol.enqueue(.data(304, body: Data(), headers: ["ETag": "new"]))
            let condition = FeedConditionalRequest(resourceURL: resource, validators: validators)
            let response = try await fetcher.fetchRefresh(from: start, conditional: condition, mode: .foreground)
            guard case .notModified(let url, let received, let sent) = response else {
                Issue.record("Expected notModified")
                return
            }
            #expect(url == final)
            #expect(received.etag == "new")
            #expect(sent == (resource == final))
            let requests = TestURLProtocol.recordedRequests()
            #expect(requests.map { $0.value(forHTTPHeaderField: "If-None-Match") }
                    == (resource == start ? ["old", nil] : [nil, "old"]))
            #expect(requests.map { $0.value(forHTTPHeaderField: "If-Modified-Since") }
                    == (resource == start ? [validators.lastModified, nil] : [nil, validators.lastModified]))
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
        #expect(url(6).contains("on_conflict=sync_identity"))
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

