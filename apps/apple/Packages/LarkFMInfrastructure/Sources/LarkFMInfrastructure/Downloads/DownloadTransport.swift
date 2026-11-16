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

/// URLSession-backed download with resume data support.
public final class URLSessionDownloadTransport: NSObject, DownloadTransporting, @unchecked Sendable {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func download(
        from url: URL,
        destination: URL,
        resumeData: Data?,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws -> DownloadTransportResult {
        try await withCheckedThrowingContinuation { continuation in
            let completion: @Sendable (URL?, URLResponse?, Error?) -> Void = { tempURL, _, error in
                if let error {
                    let ns = error as NSError
                    if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled {
                        continuation.resume(throwing: DownloadTransportError.cancelled)
                        return
                    }
                    if let resume = ns.userInfo[NSURLSessionDownloadTaskResumeData] as? Data {
                        continuation.resume(throwing: ResumeCarryError(resumeData: resume, underlying: error))
                        return
                    }
                    if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCannotParseResponse {
                        continuation.resume(throwing: DownloadTransportError.resumeInvalid)
                        return
                    }
                    continuation.resume(throwing: DownloadTransportError.network(String(describing: error)))
                    return
                }
                guard let tempURL else {
                    continuation.resume(throwing: DownloadTransportError.network("Missing temp file"))
                    return
                }
                do {
                    let fm = FileManager.default
                    if fm.fileExists(atPath: destination.path) {
                        try fm.removeItem(at: destination)
                    }
                    try fm.createDirectory(
                        at: destination.deletingLastPathComponent(),
                        withIntermediateDirectories: true
                    )
                    try fm.copyItem(at: tempURL, to: destination)
                    progress(1)
                    continuation.resume(returning: DownloadTransportResult(temporaryFileURL: destination))
                } catch {
                    continuation.resume(throwing: DownloadTransportError.network(String(describing: error)))
                }
            }

            let task: URLSessionDownloadTask
            if let resumeData {
                task = session.downloadTask(withResumeData: resumeData, completionHandler: completion)
            } else {
                task = session.downloadTask(with: url, completionHandler: completion)
            }
            task.resume()
        }
    }
}

private struct ResumeCarryError: Error {
    let resumeData: Data
    let underlying: Error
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
