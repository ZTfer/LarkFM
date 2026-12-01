import Foundation

public struct DownloadTransportResult: Sendable {
    public let temporaryFileURL: URL
    public let resumeData: Data?

    public init(temporaryFileURL: URL, resumeData: Data? = nil) {
        self.temporaryFileURL = temporaryFileURL
        self.resumeData = resumeData
    }
}

public enum DownloadTransportError: Error, Sendable, Equatable {
    case cancelled
    case resumeInvalid
    case network(String)
    case injectedFailure
}

public protocol DownloadTransporting: Sendable {
    func download(
        from url: URL,
        destination: URL,
        resumeData: Data?,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws -> DownloadTransportResult
}

/// URLSession-backed download with resume data, progress, and cancellation.
public final class URLSessionDownloadTransport: DownloadTransporting, @unchecked Sendable {
    private let bridge: Bridge
    private let session: URLSession

    public init(configuration: URLSessionConfiguration = .default) {
        let bridge = Bridge()
        let config = (configuration.copy() as? URLSessionConfiguration) ?? configuration
        self.bridge = bridge
        self.session = URLSession(configuration: config, delegate: bridge, delegateQueue: nil)
    }

    deinit {
        session.invalidateAndCancel()
    }

    public func download(
        from url: URL,
        destination: URL,
        resumeData: Data?,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws -> DownloadTransportResult {
        let taskBox = TaskBox()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let transfer = Transfer(
                    destination: destination,
                    progress: progress,
                    continuation: continuation
                )
                let task: URLSessionDownloadTask
                if let resumeData, !resumeData.isEmpty {
                    task = session.downloadTask(withResumeData: resumeData)
                } else {
                    task = session.downloadTask(with: url)
                }
                bridge.store(transfer, for: task.taskIdentifier)
                taskBox.store(task)
                if Task.isCancelled {
                    task.cancel()
                } else {
                    task.resume()
                }
            }
        } onCancel: {
            taskBox.cancel()
        }
    }
}

private final class TaskBox: @unchecked Sendable {
    private let lock = NSLock()
    private var task: URLSessionDownloadTask?

    func store(_ task: URLSessionDownloadTask) {
        lock.lock()
        self.task = task
        lock.unlock()
    }

    func cancel() {
        lock.lock()
        let task = task
        lock.unlock()
        task?.cancel()
    }
}

private final class Transfer: @unchecked Sendable {
    let destination: URL
    let progress: @Sendable (Double) -> Void
    let continuation: CheckedContinuation<DownloadTransportResult, Error>
    private let lock = NSLock()
    private var resumed = false
    private var staged: Result<DownloadTransportResult, Error>?

    init(
        destination: URL,
        progress: @escaping @Sendable (Double) -> Void,
        continuation: CheckedContinuation<DownloadTransportResult, Error>
    ) {
        self.destination = destination
        self.progress = progress
        self.continuation = continuation
    }

    func stage(_ result: Result<DownloadTransportResult, Error>) {
        lock.lock()
        staged = result
        lock.unlock()
    }

    func finish(error: Error?) {
        lock.lock()
        if resumed {
            lock.unlock()
            return
        }
        resumed = true
        let result: Result<DownloadTransportResult, Error>
        if let error {
            result = .failure(error)
        } else if let staged {
            result = staged
        } else {
            result = .failure(DownloadTransportError.network("Missing temp file"))
        }
        lock.unlock()
        switch result {
        case .success(let value):
            continuation.resume(returning: value)
        case .failure(let error):
            continuation.resume(throwing: error)
        }
    }
}

private final class Bridge: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var transfers: [Int: Transfer] = [:]

    func store(_ transfer: Transfer, for taskIdentifier: Int) {
        lock.lock()
        transfers[taskIdentifier] = transfer
        lock.unlock()
    }

    private func transfer(for taskIdentifier: Int) -> Transfer? {
        lock.lock()
        let transfer = transfers[taskIdentifier]
        lock.unlock()
        return transfer
    }

    private func remove(taskIdentifier: Int) -> Transfer? {
        lock.lock()
        let transfer = transfers.removeValue(forKey: taskIdentifier)
        lock.unlock()
        return transfer
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard totalBytesExpectedToWrite > 0,
              let transfer = transfer(for: downloadTask.taskIdentifier) else { return }
        let fraction = min(1, max(0, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)))
        transfer.progress(fraction)
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        guard let transfer = transfer(for: downloadTask.taskIdentifier) else { return }
        if let response = downloadTask.response as? HTTPURLResponse,
           !(200..<300).contains(response.statusCode) {
            transfer.stage(.failure(DownloadTransportError.network("HTTP \(response.statusCode)")))
            return
        }
        let destination = transfer.destination
        do {
            let fm = FileManager.default
            if fm.fileExists(atPath: destination.path) {
                try fm.removeItem(at: destination)
            }
            try fm.createDirectory(
                at: destination.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try fm.copyItem(at: location, to: destination)
            transfer.progress(1)
            transfer.stage(.success(DownloadTransportResult(temporaryFileURL: destination)))
        } catch {
            transfer.stage(.failure(DownloadTransportError.network(String(describing: error))))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let transfer = remove(taskIdentifier: task.taskIdentifier) else { return }
        transfer.finish(error: error.map(Self.map))
    }

    private static func map(_ error: Error) -> Error {
        let ns = error as NSError
        if let resume = ns.userInfo[NSURLSessionDownloadTaskResumeData] as? Data, !resume.isEmpty {
            return DownloadResumeCarryError(resumeData: resume, underlying: error)
        }
        if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled {
            return DownloadTransportError.cancelled
        }
        if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCannotParseResponse {
            return DownloadTransportError.resumeInvalid
        }
        return DownloadTransportError.network(String(describing: error))
    }
}

/// Carries URLSession resume data alongside the failure that produced it (e.g. pause cancellation).
public struct DownloadResumeCarryError: Error, Sendable {
    public let resumeData: Data
    public let underlying: any Error

    public init(resumeData: Data, underlying: any Error) {
        self.resumeData = resumeData
        self.underlying = underlying
    }
}

/// Test double that writes bytes or injects failures.
public struct ScriptedDownloadTransport: DownloadTransporting {
    public enum Script: Sendable {
        case succeed(Data)
        case fail(DownloadTransportError)
        case resumeThenSucceed(Data)
    }

    private let script: Script

    public init(script: Script) {
        self.script = script
    }

    public func download(
        from url: URL,
        destination: URL,
        resumeData: Data?,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws -> DownloadTransportResult {
        _ = url
        switch script {
        case .succeed(let data):
            progress(0.5)
            try data.write(to: destination, options: .atomic)
            progress(1)
            return DownloadTransportResult(temporaryFileURL: destination)
        case .fail(let error):
            throw error
        case .resumeThenSucceed(let data):
            if resumeData == nil {
                throw DownloadTransportError.resumeInvalid
            }
            progress(0.8)
            try data.write(to: destination, options: .atomic)
            progress(1)
            return DownloadTransportResult(temporaryFileURL: destination)
        }
    }
}
