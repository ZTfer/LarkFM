import Foundation
import LarkFMCore
import LarkFMInfrastructure

/// Maps domain errors, status enums, and known English infrastructure messages to String Catalog copy.
enum UserFacingText {
    static func error(_ error: Error) -> String {
        if let feed = error as? FeedContractError {
            return feedContract(feed)
        }
        if let fetch = error as? FeedFetchError {
            return feedFetch(fetch)
        }
        if let persistence = error as? PersistenceError {
            return persistenceError(persistence)
        }
        if let opml = error as? OPMLError {
            return opmlError(opml)
        }
        if let auth = error as? SyncAuthError {
            return syncAuth(auth)
        }
        if let bridge = error as? SyncBridgeError {
            return syncBridge(bridge)
        }
        if let store = error as? StoreBootstrapError {
            return storeBootstrap(store)
        }
        if let download = error as? DownloadFileStoreError {
            return downloadFileStore(download)
        }
        if let localized = error as? LocalizedError, let description = localized.errorDescription, !description.isEmpty {
            return description
        }
        return message(String(describing: error))
    }

    /// Localizes known English messages / contract codes stored in snapshots or phase payloads.
    static func message(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return trimmed }

        switch trimmed {
        case "Unavailable":
            return String(localized: "Unavailable")
        case "Could not open library.":
            return String(localized: "Could not open library.")
        case "Storage was forced to fail for recovery testing.":
            return String(localized: "Storage was forced to fail for recovery testing.")
        case "Not enough disk space.":
            return String(localized: "Not enough disk space.")
        case "Playback failed":
            return String(localized: "Playback failed")
        case "Store unavailable":
            return String(localized: "Store unavailable")
        case "Library is not ready.":
            return String(localized: "Library is not ready.")
        case "missing store URL":
            return String(localized: "missing store URL")
        case "empty-url":
            return String(localized: "Enter an RSS URL.")
        case "unsupported-scheme":
            return String(localized: "Unsupported URL scheme.")
        case "invalid-url":
            return String(localized: "Invalid URL.")
        case "unsupported-feed":
            return String(localized: "Unsupported feed format.")
        case "malformed-xml":
            return String(localized: "Malformed feed XML.")
        case "unidentifiable-episode":
            return String(localized: "Episode could not be identified.")
        default:
            return trimmed
        }
    }

    static func downloadStatus(_ status: DownloadJobStatus) -> String {
        switch status {
        case .pending: String(localized: "Pending")
        case .downloading: String(localized: "Downloading")
        case .paused: String(localized: "Paused")
        case .failed: String(localized: "Failed")
        case .completed: String(localized: "Completed")
        }
    }

    static func syncStatus(_ status: SyncResultStatus) -> String {
        switch status {
        case .success: String(localized: "Success")
        case .partial: String(localized: "Partial")
        case .pullFailed: String(localized: "Pull failed")
        case .skipped: String(localized: "Skipped")
        case .failed: String(localized: "Failed")
        }
    }

    static func playbackStatus(_ status: PlaybackStatus) -> String {
        switch status {
        case .idle: String(localized: "Idle")
        case .loading: String(localized: "Loading…")
        case .buffering: String(localized: "Buffering…")
        case .playing: String(localized: "Playing")
        case .paused: String(localized: "Paused")
        case .ended: String(localized: "Ended")
        case .failed(let raw): message(raw)
        }
    }

    // MARK: - Private

    private static func feedContract(_ error: FeedContractError) -> String {
        switch error {
        case .emptyURL:
            return String(localized: "Enter an RSS URL.")
        case .unsupportedScheme(let scheme):
            return String(localized: "Unsupported URL scheme: \(scheme)")
        case .invalidURL:
            return String(localized: "Invalid URL.")
        case .unsupportedFeed:
            return String(localized: "Unsupported feed format.")
        case .malformedXML:
            return String(localized: "Malformed feed XML.")
        case .unidentifiableEpisode:
            return String(localized: "Episode could not be identified.")
        }
    }

    private static func feedFetch(_ error: FeedFetchError) -> String {
        switch error {
        case .invalidResponse:
            return String(localized: "Invalid server response.")
        case .httpStatus(let code):
            return String(localized: "Server returned HTTP \(code).")
        case .responseTooLarge(let bytes):
            return String(localized: "Response too large (\(bytes) bytes).")
        case .tooManyRedirects:
            return String(localized: "Too many redirects.")
        case .transport(let detail):
            return String(localized: "Network error: \(detail)")
        }
    }

    private static func persistenceError(_ error: PersistenceError) -> String {
        switch error {
        case .storeUnavailable(let detail):
            return String(localized: "Library unavailable: \(message(detail))")
        case .saveFailed(let detail):
            return String(localized: "Save failed: \(message(detail))")
        case .notFound:
            return String(localized: "Item not found.")
        case .duplicateRejected:
            return String(localized: "Duplicate rejected.")
        }
    }

    private static func opmlError(_ error: OPMLError) -> String {
        switch error {
        case .empty:
            return String(localized: "OPML file is empty.")
        case .invalidXML:
            return String(localized: "Invalid OPML XML.")
        case .noFeeds:
            return String(localized: "No podcast feeds found in OPML.")
        }
    }

    private static func syncAuth(_ error: SyncAuthError) -> String {
        switch error {
        case .sessionExpired:
            return String(localized: "Your session expired. Sign in again to sync.")
        case .confirmEmail:
            return String(localized: "Check your email to confirm your account, then sign in.")
        case .invalidCallback:
            return String(localized: "The Google sign-in response was invalid. Try again.")
        case .notConfigured:
            return String(localized: "Cloud sync is not configured.")
        case .http(let status, _):
            return String(localized: "Authentication failed (HTTP \(status)).")
        case .keychain:
            return String(localized: "Keychain access failed.")
        case .decoding:
            return String(localized: "Could not decode server response.")
        }
    }

    private static func syncBridge(_ error: SyncBridgeError) -> String {
        switch error {
        case .mergeFailed(let table, let count):
            return String(localized: "Sync merge failed for \(table) (\(count) rows).")
        }
    }

    private static func storeBootstrap(_ error: StoreBootstrapError) -> String {
        switch error {
        case .openFailed(let detail):
            return String(localized: "Could not open library: \(message(detail))")
        case .injectedFailure:
            return String(localized: "Storage was forced to fail for recovery testing.")
        }
    }

    private static func downloadFileStore(_ error: DownloadFileStoreError) -> String {
        switch error {
        case .rootUnavailable:
            return String(localized: "Download folder unavailable.")
        case .writeFailed:
            return String(localized: "Could not write download file.")
        case .missingSource:
            return String(localized: "Download source missing.")
        case .spaceInsufficient:
            return String(localized: "Not enough disk space.")
        }
    }
}
