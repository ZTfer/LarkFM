import LarkFMCore
import LarkFMInfrastructure
import SwiftUI

struct DownloadsView: View {
    let services: ApplicationServices
    let subscriptions: [SubscriptionSnapshot]
    @Binding var mode: StorageMode
    let onOpen: (EpisodeSnapshot) -> Void

    @State private var snapshot: StorageSnapshot?
    @State private var artworkRevision: UInt64 = 0
    @State private var artworkBytes: Int64 = 0
    @State private var metadata: [String: EpisodeSnapshot] = [:]
    @State private var editing = false
    @State private var selected: Set<String> = []
    @State private var cleanupPlan: CleanupPlan?
    @State private var lastReport: CleanupReport?
    @State private var busy = false
    @State private var missingDownload = false

    private var coordinator: DownloadCoordinator? { services.downloadCoordinator }

    private struct Revision: Equatable {
        let assets: UInt64
        let downloads: UInt64
        let library: UInt64
        let transfers: [DownloadJobStatus]
    }

    private var revision: Revision {
        Revision(
            assets: coordinator?.assetRevision ?? 0,
            downloads: services.downloadRevision,
            library: services.libraryRevision,
            transfers: coordinator?.jobs.map(\.status) ?? []
        )
    }

    private var visibleEpisodes: [StorageSnapshot.Episode] {
        if case .podcast(let key) = mode {
            return snapshot?.podcasts.first { $0.id == key }?.episodes ?? []
        }
        return snapshot?.episodes ?? []
    }

    var body: some View {
        VStack(spacing: 16) {
            if let snapshot {
                StorageHeader(audio: snapshot.audio, artwork: artworkBytes, other: snapshot.other)
                    .padding(.horizontal, 16)
                    .padding(.top, 4)
                controls
                    .padding(.horizontal, 16)
                    .disabled(busy)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        if let lastReport { reportView(lastReport) }
                        if let coordinator, !coordinator.jobs.isEmpty {
                            ActiveDownloadsView(coordinator: coordinator)
                        }
                        downloads(snapshot)
                    }
                    .padding(.horizontal, 16)
                }
                .id(mode)
                .accessibilityIdentifier("larkfm.storage.list")
                .contentMargins(.bottom, services.playback?.current == nil ? 12 : 88, for: .scrollContent)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityIdentifier("larkfm.storage.loading")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("larkfm.storage.root")
        .task {
            let changes = NotificationCenter.default.notifications(named: ArtworkImageLoader.diskCacheDidChange)
            for await _ in changes.map({ _ in () }) {
                artworkRevision &+= 1
            }
        }
        .task(id: artworkRevision) {
            guard artworkRevision > 0 else { return }
            do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
            guard let bytes = await services.cleanupService?.artworkBytes(), !Task.isCancelled else { return }
            artworkBytes = bytes
        }
        .task(id: [coordinator?.assetRevision ?? 0, services.libraryRevision]) {
            let ids = Set(coordinator?.assets.filter(\.isValid).map(\.id) ?? [])
            guard let episodes = try? await services.episodes(withIDs: ids), !Task.isCancelled else { return }
            metadata = Dictionary(uniqueKeysWithValues: episodes.map { ($0.compositeKey, $0) })
        }
        .task(id: revision) {
            // Coalesce status changes during batch transfers, ignoring progress ticks.
            if snapshot != nil {
                do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
            }
            await reload()
        }
        .onChange(of: mode) { _, _ in finishEditing() }
        .alert("Download Unavailable", isPresented: $missingDownload) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("The downloaded audio is missing. Download the episode again to play it offline.")
        }
        .confirmationDialog(
            cleanupDialogTitle,
            isPresented: Binding(
                get: { cleanupPlan != nil },
                set: { if !$0 { cleanupPlan = nil } }
            ),
            titleVisibility: .visible,
            presenting: cleanupPlan
        ) { plan in
            Button("Clean Up", role: .destructive) {
                busy = true
                Task {
                    lastReport = await services.cleanUpDownloads(plan.scope, confirmed: plan)
                    finishEditing()
                    busy = false
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { plan in
            Text(cleanupMessage(for: plan.scope, estimate: plan.estimate))
        }
    }

    private func cleanupMessage(for scope: CleanupScope, estimate: CleanupEstimate) -> String {
        let details = String(localized: "About \(estimate.candidateCount) files (\(byteLabel(estimate.estimatedBytes))). Protected: \(estimate.protectedCount).")
        switch scope {
        case .artwork, .globalPlayedDownloads, .globalKeepNewest, .allCaches:
            return String(localized: "This applies to all podcasts.") + "\n" + details
        case .selection, .episode, .podcast, .keepNewest:
            return details
        }
    }

    private var controls: some View {
        HStack(spacing: 12) {
            if editing {
                let allIDs = Set(visibleEpisodes.map(\.id))
                Button(selected == allIDs ? "Deselect All" : "Select All") {
                    selected = selected == allIDs ? [] : allIDs
                }
                .disabled(allIDs.isEmpty)
                .accessibilityIdentifier("larkfm.storage.selectAll")
            } else if case .podcast(let key) = mode {
                Button { mode = .podcasts } label: {
                    Label(feed(for: key)?.title ?? String(localized: "Podcasts"), systemImage: "chevron.left")
                        .lineLimit(1)
                }
                .help("Podcasts")
                .accessibilityIdentifier("larkfm.storage.back")
            } else {
                StorageModePicker(mode: $mode)
            }
            Spacer(minLength: 0)
            Menu("Clean Up…") {
                Section("All Podcasts") {
                    Button("Clear Artwork Cache…") { prepareCleanup(.artwork) }
                    Button("Remove Played Downloads…") { prepareCleanup(.globalPlayedDownloads) }
                    Button("Keep Newest 5 Downloads…") { prepareCleanup(.globalKeepNewest(5)) }
                    Button("Keep Newest 10 Downloads…") { prepareCleanup(.globalKeepNewest(10)) }
                    Divider()
                    Button("Clear All Caches…", role: .destructive) { prepareCleanup(.allCaches) }
                }
            }
            .fixedSize()
            .accessibilityIdentifier("larkfm.storage.cleanup")
            if editing {
                if busy {
                    ProgressView().controlSize(.small)
                } else if !selected.isEmpty {
                    Text("\(selected.count) selected").foregroundStyle(.secondary).lineLimit(1)
                        .accessibilityIdentifier("larkfm.storage.selectedCount")
                }
                Button("Delete", role: .destructive) { prepareCleanup(.selection(selected)) }
                    .foregroundStyle(selected.isEmpty ? Color.secondary : Color.red)
                    .disabled(selected.isEmpty)
                    .accessibilityIdentifier("larkfm.storage.delete")
                Button("Done", action: finishEditing)
                    .accessibilityIdentifier("larkfm.storage.done")
            } else {
                if busy { ProgressView().controlSize(.small) }
                Button("Edit") { editing = true }
                    .accessibilityIdentifier("larkfm.storage.edit")
            }
        }
        .font(.system(size: 12))
        .buttonStyle(.plain)
        .frame(height: 24)
    }

    @ViewBuilder
    private func downloads(_ snapshot: StorageSnapshot) -> some View {
        if snapshot.episodes.isEmpty {
            if coordinator?.jobs.isEmpty != false {
                ContentUnavailableView("No downloaded episodes", systemImage: "externaldrive")
                    .frame(maxWidth: .infinity, minHeight: 180)
                    .accessibilityIdentifier("larkfm.storage.empty")
            }
        } else if mode == .podcasts {
            ForEach(snapshot.podcasts) { group in
                let podcast = feed(for: group.id)
                let title = podcast?.title ?? group.id.rawValue
                HStack(alignment: .top, spacing: 8) {
                    if editing { selectionToggle(title, ids: Set(group.episodes.map(\.id))) }
                    PodcastLibraryRow(
                        title: title,
                        metadata: podcastMetadata(group),
                        summary: podcast?.summary,
                        artworkURL: podcast?.artworkURL ?? group.episodes.first.flatMap { metadata[$0.id]?.artworkURL },
                        onOpen: {
                            if editing { toggleSelection(Set(group.episodes.map(\.id))) }
                            else { mode = .podcast(group.id) }
                        }
                    ) {
                        Button("Episodes") { mode = .podcast(group.id) }
                        Button("Remove Downloads…", role: .destructive) { prepareCleanup(.podcast(group.id)) }
                    }
                }
                if group.id != snapshot.podcasts.last?.id {
                    divider(inset: PodcastLibraryMetrics.dividerInset)
                }
            }
        } else {
            let episodes = visibleEpisodes
            ForEach(episodes) { item in
                episodeRow(item)
                if item.id != episodes.last?.id { divider(inset: 52) }
            }
        }
    }

    private func episodeRow(_ item: StorageSnapshot.Episode) -> some View {
        let asset = item.asset
        let episode = metadata[item.id]
        let title = episode?.title ?? asset.title
        return HStack(alignment: .top, spacing: 8) {
            if editing { selectionToggle(title, ids: [item.id]) }
            EpisodeFeedRow(
                title: title,
                summary: episode?.summary,
                storageSize: byteLabel(item.bytes),
                durationMs: episode?.durationMs,
                artworkURL: episode?.artworkURL ?? feed(for: asset.feedKey)?.artworkURL,
                playbackStatus: services.playback?.current?.id == item.id ? services.playback?.status : nil,
                onPlay: { play(asset) },
                onOpen: editing ? { toggleSelection([item.id]) } : episode.map { value in { onOpen(value) } }
            ) {
                if let episode { Button("Details") { onOpen(episode) } }
                Button("Play Offline") { play(asset, restart: true) }
                Button("Remove Download", role: .destructive) {
                    prepareCleanup(.episode(feedKey: asset.feedKey, episodeKey: asset.episodeKey))
                }
            }
        }
    }

    private func toggleSelection(_ ids: Set<String>) {
        if ids.isSubset(of: selected) { selected.subtract(ids) }
        else { selected.formUnion(ids) }
    }

    private func selectionToggle(_ title: String, ids: Set<String>) -> some View {
        // SwiftUI derives the mixed checkbox state from the individual episode bindings.
        let bindings = ids.map { id in
            Binding<Bool>(
                get: { selected.contains(id) },
                set: { if $0 { selected.insert(id) } else { selected.remove(id) } }
            )
        }
        return Toggle(title, sources: bindings, isOn: \.self)
        .labelsHidden()
        #if os(macOS)
        .toggleStyle(.checkbox)
        #endif
    }

    private func divider(inset: CGFloat) -> some View {
        Rectangle().fill(Color.primary.opacity(0.08))
            .frame(height: 0.5)
            .padding(.leading, inset + (editing ? 24 : 0))
            .accessibilityHidden(true)
    }

    private func reportView(_ report: CleanupReport) -> some View {
        HStack {
            VStack(alignment: .leading) {
                Text("Removed \(report.removedFiles), skipped \(report.skippedProtected), freed \(byteLabel(report.freedBytes))")
                if let failure = report.failures.first { Text(UserFacingText.message(failure)) }
            }
            Spacer()
            Button { lastReport = nil } label: { Image(systemName: "xmark") }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Close"))
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .accessibilityIdentifier("larkfm.storage.report")
    }

    private func feed(for key: FeedKey) -> FeedSnapshot? {
        subscriptions.first { $0.feedKey == key }?.feed
    }

    private func podcastMetadata(_ group: StorageSnapshot.Podcast) -> String {
        let size = byteLabel(group.bytes)
        return group.episodes.count == 1
            ? String(localized: "\(size) · 1 episode")
            : String(localized: "\(size) · \(group.episodes.count) episodes")
    }

    private func byteLabel(_ bytes: Int64) -> String {
        bytes.formatted(.byteCount(style: .file, spellsOutZero: false))
    }

    private func play(_ asset: DownloadAssetSnapshot, restart: Bool = false) {
        Task {
            let available = restart
                ? await services.playDownloaded(asset)
                : await services.toggleDownloadedPlayback(asset)
            missingDownload = !available
        }
    }

    private func finishEditing() {
        editing = false
        selected.removeAll()
    }

    private func prepareCleanup(_ scope: CleanupScope) {
        guard !busy, let cleanup = services.cleanupService else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                cleanupPlan = try await cleanup.prepare(scope)
            } catch {
                lastReport = CleanupReport(
                    removedFiles: 0, skippedProtected: 0, freedBytes: 0, failures: [UserFacingText.error(error)]
                )
            }
        }
    }

    private func reload() async {
        let previousArtworkRevision = artworkRevision
        guard let current = await services.cleanupService?.storageSnapshot(), !Task.isCancelled else { return }
        // A cache notification during the scan owns the newer artwork count.
        if previousArtworkRevision == artworkRevision { artworkBytes = current.artwork }
        let ids = Set(current.episodes.map(\.id))
        snapshot = current
        selected.formIntersection(ids)
        if case .podcast(let key) = mode, !current.podcasts.contains(where: { $0.id == key }) {
            mode = .podcasts
        }
    }

    private var cleanupDialogTitle: String {
        switch cleanupPlan?.scope {
        case .globalPlayedDownloads:
            return String(localized: "Remove downloaded episodes marked played?")
        case .selection:
            return String(localized: "Delete selected downloads?")
        case .episode:
            return String(localized: "Delete this download?")
        case .podcast:
            return String(localized: "Delete all downloads for this podcast?")
        case .artwork:
            return String(localized: "Clear cached artwork? Downloads will be kept.")
        case .allCaches:
            return String(localized: "Clear downloaded audio and artwork caches?")
        case .keepNewest, .globalKeepNewest:
            return String(localized: "Delete older downloads?")
        case nil:
            return String(localized: "Clean up downloads?")
        }
    }
}

private struct ActiveDownloadsView: View {
    let coordinator: DownloadCoordinator

    var body: some View {
        ForEach(coordinator.jobs) { job in
            VStack(alignment: .leading, spacing: 6) {
                Text(job.title.isEmpty ? String(localized: "Untitled") : job.title)
                    .lineLimit(2)
                ProgressView(value: job.progress)
                HStack {
                    Text(UserFacingText.downloadStatus(job.status))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    switch job.status {
                    case .downloading, .pending:
                        Button("Pause") {
                            Task { await coordinator.pause(feedKey: job.feedKey, episodeKey: job.episodeKey) }
                        }
                        .accessibilityIdentifier("larkfm.downloads.pause")
                    case .paused, .failed:
                        Button("Resume") {
                            Task { await coordinator.resume(feedKey: job.feedKey, episodeKey: job.episodeKey) }
                        }
                        .accessibilityIdentifier("larkfm.downloads.resume")
                    case .completed:
                        EmptyView()
                    }
                    Button("Cancel", role: .destructive) {
                        Task { await coordinator.cancel(feedKey: job.feedKey, episodeKey: job.episodeKey) }
                    }
                    .accessibilityIdentifier("larkfm.downloads.cancel")
                }
                .buttonStyle(.borderless)
                if let error = job.errorMessage {
                    Text(UserFacingText.message(error)).font(.caption2).foregroundStyle(.red)
                }
            }
        }
        .accessibilityIdentifier("larkfm.downloads.active")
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
                        .accessibilityIdentifier("larkfm.downloads.batch.submit")
                } else {
                    Button("Done") { dismiss() }
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(20)
        .frame(minWidth: 440, minHeight: 360)
        .interactiveDismissDisabled(isSubmitting)
        .accessibilityIdentifier("larkfm.downloads.batch")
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
