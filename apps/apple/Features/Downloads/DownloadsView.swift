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
    @State private var missingDownload = false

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
                                            Task {
                                                await services.downloadCoordinator?.pause(
                                                    feedKey: job.feedKey,
                                                    episodeKey: job.episodeKey
                                                )
                                            }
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
                                Button("Play Offline") {
                                    Task {
                                        missingDownload = !(await services.playDownloaded(asset))
                                    }
                                }
                                .buttonStyle(.borderless)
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
        .alert("Download Unavailable", isPresented: $missingDownload) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("The downloaded audio is missing. Download the episode again to play it offline.")
        }
        .task(id: services.downloadCoordinator?.assetRevision) {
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


struct EpisodeBatchDownloadView: View {
    let services: ApplicationServices
    let podcast: SubscriptionSnapshot

    @Environment(\.dismiss) private var dismiss
    @State private var episodes: [EpisodeSnapshot] = []
    @State private var selected: Set<String> = []
    @State private var nextOffset: Int? = 0
    @State private var isLoading = false
    @State private var isSubmitting = false
    @State private var errorMessage: String?
    @State private var result: BatchDownloadResult?

    private let pageSize = 50

    private var unavailableIDs: Set<String> {
        guard let downloads = services.downloadCoordinator else { return [] }
        let assets = downloads.assets.filter { $0.feedKey == podcast.feedKey && $0.isValid }.map(\.id)
        let jobs = downloads.jobs.filter { $0.feedKey == podcast.feedKey && $0.status != .failed }.map(\.id)
        return Set(assets + jobs)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Select Episodes to Download")
                .font(.headline)
            Text(podcast.feed?.title ?? podcast.feedKey.rawValue)
                .foregroundStyle(.secondary)
            if let result {
                Text("\(result.added) queued, \(result.alreadyPresent) already added, \(result.failed) failed")
                    .accessibilityAddTraits(.updatesFrequently)
            } else {
                episodeList
                    .disabled(isSubmitting)
            }
            HStack {
                if result == nil {
                    Text("\(selected.subtracting(unavailableIDs).count) selected")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if result == nil {
                    Button("Cancel", role: .cancel) { dismiss() }
                        .disabled(isSubmitting)
                    if isSubmitting { ProgressView().controlSize(.small) }
                    Button("Download Selected") { Task { await submit() } }
                        .keyboardShortcut(.defaultAction)
                        .disabled(selected.subtracting(unavailableIDs).isEmpty || isSubmitting)
                } else {
                    Button("Done") { dismiss() }
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(20)
        .frame(minWidth: 440, minHeight: 360)
        .interactiveDismissDisabled(isSubmitting)
        .task { await loadMore() }
    }

    private var episodeList: some View {
        let unavailable = unavailableIDs
        return List {
            ForEach(episodes) { episode in
                let id = episode.compositeKey
                let canDownload = episode.enclosureURL != nil && !unavailable.contains(id)
                Toggle(isOn: Binding(
                    get: { canDownload && selected.contains(id) },
                    set: { enabled in
                        if enabled { selected.insert(id) }
                        else { selected.remove(id) }
                    }
                )) {
                    VStack(alignment: .leading) {
                        Text(episode.title.isEmpty ? String(localized: "Untitled") : episode.title)
                        if unavailable.contains(id) {
                            Text("Already downloaded or in queue").font(.caption).foregroundStyle(.secondary)
                        } else if episode.enclosureURL == nil {
                            Text("Audio unavailable").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                #if os(macOS)
                .toggleStyle(.checkbox)
                #endif
                .disabled(!canDownload)
            }
            if let errorMessage {
                Text(errorMessage).foregroundStyle(.secondary)
            }
            if isLoading {
                ProgressView().controlSize(.small)
            } else if nextOffset != nil {
                Button(errorMessage == nil ? "Load More" : "Retry") { Task { await loadMore() } }
            } else if episodes.isEmpty {
                Text("No episodes available")
                    .foregroundStyle(.secondary)
            }
        }
        .listStyle(.plain)
    }

    private func loadMore() async {
        guard !isLoading, let nextOffset, let repository = services.subscriptionRepository else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let page = try await repository.listEpisodes(feedKey: podcast.feedKey, limit: pageSize, offset: nextOffset)
            guard !Task.isCancelled else { return }
            let known = Set(episodes.map(\.compositeKey))
            episodes.append(contentsOf: page.filter { !known.contains($0.compositeKey) })
            self.nextOffset = page.count == pageSize ? nextOffset + page.count : nil
        } catch {
            if !Task.isCancelled { errorMessage = UserFacingText.error(error) }
        }
    }

    private func submit() async {
        let targets = selected.subtracting(unavailableIDs)
        guard !isSubmitting, !targets.isEmpty else { return }
        isSubmitting = true
        defer { isSubmitting = false }
        result = await services.downloadEpisodes(episodes.filter { targets.contains($0.compositeKey) })
    }
}
