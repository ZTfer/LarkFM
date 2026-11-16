import Foundation
import LarkFMCore
import Observation

public enum ApplicationServicesPhase: Equatable, Sendable {
    case idle
    case loading
    case ready
    case unavailable(message: String)
}

/// App-scoped service root. Lives across page navigation; owns persistence and future services.
@MainActor
@Observable
public final class ApplicationServices {
    public private(set) var phase: ApplicationServicesPhase = .idle
    public private(set) var lastErrorMessage: String?

    public private(set) var subscriptionRepository: (any SubscriptionRepository)?

    /// Bumped when the library catalog changes so UI can reload.
    public var libraryRevision: UInt64 = 0

    private var store: PersistenceStore?
    private let configurationFactory: @Sendable () throws -> PersistenceStoreConfiguration

    public init(
        configurationFactory: @escaping @Sendable () throws -> PersistenceStoreConfiguration = {
            PersistenceStoreConfiguration()
        }
    ) {
        self.configurationFactory = configurationFactory
    }

    public func bootstrap() {
        phase = .loading
        lastErrorMessage = nil
        do {
            let configuration = try configurationFactory()
            let opened = try PersistenceStore.open(configuration)
            store = opened
            subscriptionRepository = opened.makeSubscriptionRepository()
            phase = .ready
        } catch StoreBootstrapError.injectedFailure {
            store = nil
            subscriptionRepository = nil
            lastErrorMessage = "Storage was forced to fail for recovery testing."
            phase = .unavailable(message: lastErrorMessage ?? "Unavailable")
        } catch StoreBootstrapError.openFailed(let detail) {
            store = nil
            subscriptionRepository = nil
            lastErrorMessage = detail
            phase = .unavailable(message: detail)
        } catch {
            store = nil
            subscriptionRepository = nil
            let message = String(describing: error)
            lastErrorMessage = message
            phase = .unavailable(message: message)
        }
    }

    /// Retries opening the store. Never deletes the on-disk library.
    public func retryOpenStore() {
        bootstrap()
    }
}
