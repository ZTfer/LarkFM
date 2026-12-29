import Foundation
import LarkFMCore
import SwiftData

@ModelActor
public actor DownloadStore: DownloadRepository {
    init(modelContainer: ModelContainer, modelExecutor: DefaultSerialModelExecutor) {
        self.modelContainer = modelContainer
        self.modelExecutor = modelExecutor
    }

    public func listAssets() async throws -> [DownloadAssetSnapshot] {
        let descriptor = FetchDescriptor<DownloadAssetRecord>(
            sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]
        )
        return try modelContext.fetch(descriptor).map(makeAssetSnapshot(from:))
    }

    public func listJobs() async throws -> [DownloadJobSnapshot] {
        let descriptor = FetchDescriptor<DownloadJobRecord>(
            sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]
        )
        return try modelContext.fetch(descriptor).map(makeJobSnapshot(from:))
    }

    public func fetchAsset(feedKey: FeedKey, episodeKey: EpisodeKey) async throws -> DownloadAssetSnapshot? {
        let key = "\(feedKey.rawValue)|\(episodeKey.rawValue)"
        guard let record = try fetchAssetRecord(compositeKey: key) else { return nil }
        return makeAssetSnapshot(from: record)
    }

    public func fetchJob(feedKey: FeedKey, episodeKey: EpisodeKey) async throws -> DownloadJobSnapshot? {
        let key = "\(feedKey.rawValue)|\(episodeKey.rawValue)"
        guard let record = try fetchJobRecord(compositeKey: key) else { return nil }
        return makeJobSnapshot(from: record)
    }

    public func fetchResumeData(feedKey: FeedKey, episodeKey: EpisodeKey) async throws -> Data? {
        let key = "\(feedKey.rawValue)|\(episodeKey.rawValue)"
        return try fetchJobRecord(compositeKey: key)?.resumeDataBlob
    }

    public func upsertJob(_ job: DownloadJobSnapshot) async throws {
        try saveJob(job, resumeData: nil)
    }

    public func upsertJob(_ job: DownloadJobSnapshot, resumeData: Data?) async throws {
        try saveJob(job, resumeData: resumeData)
    }

    func enqueueIfNeeded(_ job: DownloadJobSnapshot, files: DownloadFileStore) throws -> Bool {
        if let asset = try fetchAssetRecord(compositeKey: job.compositeKey),
           asset.isValid, let path = asset.relativePath, files.fileExists(relativePath: path) {
            return false
        }
        if let existing = try fetchJobRecord(compositeKey: job.compositeKey),
           let status = DownloadJobStatus(rawValue: existing.statusRaw),
           status == .pending || status == .downloading || status == .paused {
            return false
        }
        try saveJob(job, resumeData: nil)
        return true
    }

    func pausePendingJob(feedKey: FeedKey, episodeKey: EpisodeKey) throws {
        let key = "\(feedKey.rawValue)|\(episodeKey.rawValue)"
        guard let record = try fetchJobRecord(compositeKey: key),
              record.statusRaw == DownloadJobStatus.pending.rawValue else { return }
        record.statusRaw = DownloadJobStatus.paused.rawValue
        record.updatedAt = Date()
        try saveOrRollback()
    }

    private func saveJob(_ job: DownloadJobSnapshot, resumeData: Data?) throws {
        let key = job.compositeKey
        if let record = try fetchJobRecord(compositeKey: key) {
            record.title = job.title
            record.enclosureURL = job.enclosureURL
            record.statusRaw = job.status.rawValue
            record.progress = job.progress
            record.errorMessage = job.errorMessage
            record.updatedAt = job.updatedAt
            if job.status == .completed || job.status == .failed {
                record.resumeDataBlob = nil
            } else if let resumeData {
                record.resumeDataBlob = resumeData.isEmpty ? nil : resumeData
            }
        } else {
            modelContext.insert(
                DownloadJobRecord(
                    feedKey: job.feedKey.rawValue,
                    episodeKey: job.episodeKey.rawValue,
                    title: job.title,
                    enclosureURL: job.enclosureURL,
                    statusRaw: job.status.rawValue,
                    progress: job.progress,
                    errorMessage: job.errorMessage,
                    resumeDataBlob: resumeData,
                    updatedAt: job.updatedAt
                )
            )
        }
        try saveOrRollback()
    }

    public func upsertAsset(_ asset: DownloadAssetSnapshot) async throws {
        let key = asset.compositeKey
        if let record = try fetchAssetRecord(compositeKey: key) {
            record.title = asset.title
            record.enclosureURL = asset.enclosureURL
            record.relativePath = asset.relativePath
            record.byteSize = asset.byteSize
            record.isValid = asset.isValid
            record.updatedAt = asset.updatedAt
        } else {
            modelContext.insert(
                DownloadAssetRecord(
                    feedKey: asset.feedKey.rawValue,
                    episodeKey: asset.episodeKey.rawValue,
                    title: asset.title,
                    enclosureURL: asset.enclosureURL,
                    relativePath: asset.relativePath,
                    byteSize: asset.byteSize,
                    isValid: asset.isValid,
                    updatedAt: asset.updatedAt
                )
            )
        }
        try saveOrRollback()
    }

    /// The scan may overlap a completed transfer. Recheck both the record and the file
    /// on the shared writer before invalidating any download.
    func invalidateMissing(_ candidates: [DownloadAssetSnapshot], files: DownloadFileStore) throws -> Bool {
        var changed = false
        for asset in candidates {
            guard let record = try fetchAssetRecord(compositeKey: asset.id),
                  record.isValid, record.updatedAt == asset.updatedAt, record.relativePath == asset.relativePath
            else { continue }
            if let path = record.relativePath {
                do {
                    guard try StorageFile.read(files.absoluteURL(relativePath: path)) == nil else { continue }
                } catch { continue } // Unreadable does not mean missing.
            }
            record.isValid = false
            record.byteSize = nil
            record.updatedAt = Date()
            changed = true
        }
        if changed { try saveOrRollback() }
        return changed
    }

    func deleteCleanedAsset(_ asset: DownloadAssetSnapshot) throws {
        guard let record = try fetchAssetRecord(compositeKey: asset.id),
              record.updatedAt == asset.updatedAt, record.relativePath == asset.relativePath else { return }
        let failedJob = try fetchJobRecord(compositeKey: asset.id)
        modelContext.delete(record)
        if let failedJob, failedJob.statusRaw == DownloadJobStatus.failed.rawValue {
            modelContext.delete(failedJob)
        }
        try saveOrRollback()
    }

    public func deleteJob(feedKey: FeedKey, episodeKey: EpisodeKey) async throws {
        let key = "\(feedKey.rawValue)|\(episodeKey.rawValue)"
        if let record = try fetchJobRecord(compositeKey: key) {
            modelContext.delete(record)
            try saveOrRollback()
        }
    }

    public func deleteAsset(feedKey: FeedKey, episodeKey: EpisodeKey) async throws {
        let key = "\(feedKey.rawValue)|\(episodeKey.rawValue)"
        if let record = try fetchAssetRecord(compositeKey: key) {
            modelContext.delete(record)
            try saveOrRollback()
        }
    }

    public func removeAll(forFeedKey feedKey: FeedKey) async throws {
        let key = feedKey.rawValue
        let assets = try modelContext.fetch(
            FetchDescriptor<DownloadAssetRecord>(predicate: #Predicate { $0.feedKey == key })
        )
        for asset in assets { modelContext.delete(asset) }
        let jobs = try modelContext.fetch(
            FetchDescriptor<DownloadJobRecord>(predicate: #Predicate { $0.feedKey == key })
        )
        for job in jobs { modelContext.delete(job) }
        try saveOrRollback()
    }

    private func fetchAssetRecord(compositeKey: String) throws -> DownloadAssetRecord? {
        var descriptor = FetchDescriptor<DownloadAssetRecord>(
            predicate: #Predicate { $0.compositeKey == compositeKey }
        )
        descriptor.fetchLimit = 1
        return try modelContext.fetch(descriptor).first
    }

    private func fetchJobRecord(compositeKey: String) throws -> DownloadJobRecord? {
        var descriptor = FetchDescriptor<DownloadJobRecord>(
            predicate: #Predicate { $0.compositeKey == compositeKey }
        )
        descriptor.fetchLimit = 1
        return try modelContext.fetch(descriptor).first
    }

    private func makeAssetSnapshot(from record: DownloadAssetRecord) -> DownloadAssetSnapshot {
        DownloadAssetSnapshot(
            feedKey: FeedKey(rawValue: record.feedKey),
            episodeKey: EpisodeKey(rawValue: record.episodeKey, source: .guid),
            title: record.title,
            enclosureURL: record.enclosureURL,
            relativePath: record.relativePath,
            byteSize: record.byteSize,
            isValid: record.isValid,
            updatedAt: record.updatedAt
        )
    }

    private func makeJobSnapshot(from record: DownloadJobRecord) -> DownloadJobSnapshot {
        DownloadJobSnapshot(
            feedKey: FeedKey(rawValue: record.feedKey),
            episodeKey: EpisodeKey(rawValue: record.episodeKey, source: .guid),
            title: record.title,
            enclosureURL: record.enclosureURL,
            status: DownloadJobStatus(rawValue: record.statusRaw) ?? .failed,
            progress: record.progress,
            errorMessage: record.errorMessage,
            updatedAt: record.updatedAt
        )
    }
}
