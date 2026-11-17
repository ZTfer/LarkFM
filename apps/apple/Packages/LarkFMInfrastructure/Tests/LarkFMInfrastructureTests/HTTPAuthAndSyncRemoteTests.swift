import Foundation
import Testing
@testable import LarkFMCore
@testable import LarkFMInfrastructure

@Suite(.serialized)
struct HTTPAuthAndSyncRemoteTests {
    private func configuredConfig() -> SupabaseConfig {
        SupabaseConfig(url: "https://example.supabase.co", anonKey: "anon-test-key")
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
}

