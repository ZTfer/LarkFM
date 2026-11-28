import LarkFMCore
import LarkFMInfrastructure
import SwiftUI

struct DownloadsView: View {
    @Bindable var services: ApplicationServices
    @State private var audioBytes: Int64 = 0
    @State private var artworkBytes: Int64 = 0
    @State private var podcasts: [SubscriptionSnapshot] = []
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
                if let failure = report.failures.first {
                    Text(UserFacingText.message(failure))
                        .foregroundStyle(.secondary)
                }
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
                                    prepareCleanup(.episode(feedKey: asset.feedKey, episodeKey: asset.episodeKey))
                                }
                                .buttonStyle(.borderless)
                            }
                        }
                    }
                }

                Section("Cleanup") {
                    LabeledContent("Offline Audio", value: byteLabel(audioBytes))
                    LabeledContent("Artwork Cache", value: byteLabel(artworkBytes))
                    Menu("Clean Up…") {
                        Button("Clear All Caches…") { prepareCleanup(.allCaches) }
                        Button("Remove Played Downloads…") { prepareCleanup(.globalPlayedDownloads) }
                        Button("Keep Newest 5 Downloads…") { prepareCleanup(.globalKeepNewest(5)) }
                        Button("Keep Newest 10 Downloads…") { prepareCleanup(.globalKeepNewest(10)) }
                        if !podcasts.isEmpty {
                            Menu("Remove Downloads by Podcast") {
                                ForEach(podcasts) { podcast in
                                    Button(podcast.feed?.title ?? podcast.feedKey.rawValue) {
                                        prepareCleanup(.podcast(podcast.feedKey))
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        .task(id: services.downloadCoordinator?.revision) {
            await reloadUsage()
        }
        .confirmationDialog(
            cleanupDialogTitle,
            isPresented: Binding(
                get: { cleanupConfirm != nil },
                set: { if !$0 { cleanupConfirm = nil } }
            ),
            titleVisibility: .visible,
            presenting: cleanupConfirm
        ) { scope in
            Button("Clean Up", role: .destructive) {
                Task {
                    lastReport = await services.cleanupService?.perform(scope)
                    cleanupConfirm = nil
                    services.downloadRevision &+= 1
                    await reloadUsage()
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            if let estimate = cleanupEstimate {
                Text("About \(estimate.candidateCount) files (\(byteLabel(estimate.estimatedBytes))). Protected: \(estimate.protectedCount).")
            }
        }
    }

    private func prepareCleanup(_ scope: CleanupScope) {
        Task {
            cleanupEstimate = await services.cleanupService?.estimate(scope)
            cleanupConfirm = scope
        }
    }

    private func reloadUsage() async {
        if let usage = await services.cleanupService?.usage() {
            audioBytes = usage.audio
            artworkBytes = usage.artwork
        }
        let downloads = Set(services.downloadCoordinator?.assets.map(\.feedKey) ?? [])
        podcasts = ((try? await services.subscriptionRepository?.listSubscriptions(includingCancelled: true)) ?? [])
            .filter { downloads.contains($0.feedKey) }
    }

    private var cleanupDialogTitle: String {
        switch cleanupConfirm {
        case .globalPlayedDownloads:
            return String(localized: "Remove downloaded episodes marked played?")
        case .episode:
            return String(localized: "Delete this download?")
        case .podcast:
            return String(localized: "Delete all downloads for this podcast?")
        case .allCaches:
            return String(localized: "Clear downloaded audio and artwork caches?")
        case .keepNewest, .globalKeepNewest:
            return String(localized: "Delete older downloads?")
        case nil:
            return String(localized: "Clean up downloads?")
        }
    }

    private func byteLabel(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
