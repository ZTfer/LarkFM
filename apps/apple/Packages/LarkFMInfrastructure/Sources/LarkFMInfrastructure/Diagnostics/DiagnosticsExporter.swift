import Foundation

public enum DiagnosticsExporter: Sendable {
    public static func export(
        phase: String,
        libraryRevision: UInt64,
        queueRevision: UInt64,
        downloadRevision: UInt64,
        jobCount: Int,
        assetCount: Int,
        refreshInterval: String,
        continuousPlay: Bool,
        autoDownloadDefault: Bool,
        now: Date = Date()
    ) -> String {
        // Intentionally omit feed URLs, queries, tokens, and credentials.
        """
        LarkFM Diagnostics
        exportedAt: \(ISO8601DateFormatter().string(from: now))
        phase: \(phase)
        libraryRevision: \(libraryRevision)
        queueRevision: \(queueRevision)
        downloadRevision: \(downloadRevision)
        downloadJobs: \(jobCount)
        downloadAssets: \(assetCount)
        refreshInterval: \(refreshInterval)
        continuousPlay: \(continuousPlay)
        autoDownloadDefault: \(autoDownloadDefault)
        """
    }
}
