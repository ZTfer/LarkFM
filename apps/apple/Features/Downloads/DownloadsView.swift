import LarkFMCore
import LarkFMInfrastructure
import SwiftUI

struct DownloadsView: View {
    @Bindable var services: ApplicationServices
    @State private var cleanupConfirm: CleanupScope?
    @State private var cleanupEstimate: CleanupEstimate?
    @State private var lastReport: CleanupReport?
    @State private var keepCount = 3

    var body: some View {
        VStack(spacing: 0) {
            if let report = lastReport {
                Text(
                    "Removed \(report.removedFiles), skipped \(report.skippedProtected), freed \(byteLabel(report.freedBytes))"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(8)
            }

            List {
                Section("Active") {
                    let jobs = services.downloadCoordinator?.jobs ?? []
                    if jobs.isEmpty {
                        Text("No active downloads")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(jobs) { job in
                            VStack(alignment: .leading, spacing: 6) {
                                Text(job.title.isEmpty ? String(localized: "Untitled") : job.title)
                                ProgressView(value: job.progress)
                                HStack {
                                    Text(UserFacingText.downloadStatus(job.status))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    if job.status == .downloading || job.status == .pending {
                                        Button("Pause") {
                                            services.downloadCoordinator?.pause(
                                                feedKey: job.feedKey,
                                                episodeKey: job.episodeKey
                                            )
                                        }
                                        .buttonStyle(.borderless)
                                    }
                                    if job.status == .paused || job.status == .failed {
                                        Button("Resume") {
                                            Task {
                                                await services.downloadCoordinator?.resume(
                                                    feedKey: job.feedKey,
                                                    episodeKey: job.episodeKey
                                                )
                                            }
                                        }
                                        .buttonStyle(.borderless)
                                    }
                                    Button("Cancel", role: .destructive) {
                                        Task {
                                            await services.downloadCoordinator?.cancel(
                                                feedKey: job.feedKey,
                                                episodeKey: job.episodeKey
                                            )
                                        }
                                    }
                                    .buttonStyle(.borderless)
                                }
                                if let error = job.errorMessage {
                                    Text(UserFacingText.message(error))
                                        .font(.caption2)
                                        .foregroundStyle(.red)
                                }
                            }
                        }
                    }
                }

                Section("Completed") {
                    let assets = (services.downloadCoordinator?.assets ?? []).filter(\.isValid)
                    if assets.isEmpty {
                        Text("No downloaded episodes")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(assets) { asset in
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(asset.title.isEmpty ? String(localized: "Untitled") : asset.title)
                                    if let size = asset.byteSize {
                                        Text(byteLabel(size))
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                Button("Delete") {
                                    cleanupConfirm = .episode(
                                        feedKey: asset.feedKey,
                                        episodeKey: asset.episodeKey
                                    )
                                }
                                .buttonStyle(.borderless)
                            }
                        }
                    }
                }

                Section("Cleanup") {
                    Button("Remove played downloads…") {
                        cleanupConfirm = .globalPlayedDownloads
                    }
                    Stepper("Keep newest \(keepCount) when cleaning a podcast", value: $keepCount, in: 1...20)
                    Text("Use podcast context menu or episode delete for scoped cleanup.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Downloads")
        .task(id: cleanupConfirm.map(String.init(describing:))) {
            guard let scope = cleanupConfirm, let cleanup = services.cleanupService else { return }
            cleanupEstimate = await cleanup.estimate(scope)
        }
        .confirmationDialog(
            cleanupDialogTitle,
            isPresented: Binding(
                get: { cleanupConfirm != nil },
                set: { if !$0 { cleanupConfirm = nil; cleanupEstimate = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Clean Up", role: .destructive) {
                Task {
                    guard let scope = cleanupConfirm else { return }
                    lastReport = await services.cleanupService?.perform(scope)
                    cleanupConfirm = nil
                    cleanupEstimate = nil
                    services.downloadRevision &+= 1
                }
            }
            Button("Cancel", role: .cancel) {
                cleanupConfirm = nil
                cleanupEstimate = nil
            }
        } message: {
            if let estimate = cleanupEstimate {
                Text(
                    "About \(estimate.candidateCount) files (\(byteLabel(estimate.estimatedBytes))). Protected: \(estimate.protectedCount)."
                )
            } else {
                Text("Estimating…")
            }
        }
    }

    private var cleanupDialogTitle: String {
        switch cleanupConfirm {
        case .globalPlayedDownloads:
            return String(localized: "Remove downloaded episodes marked played?")
        case .episode:
            return String(localized: "Delete this download?")
        case .podcast:
            return String(localized: "Delete all downloads for this podcast?")
        case .keepNewest:
            return String(localized: "Delete older downloads?")
        case nil:
            return String(localized: "Clean up downloads?")
        }
    }

    private func byteLabel(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
