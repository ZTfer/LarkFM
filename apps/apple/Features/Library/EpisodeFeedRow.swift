import LarkFMCore
import LarkFMInfrastructure
import SwiftUI

/// Feed-style episode row matching the macOS home design (artwork, relative time, summary, play pill).
struct EpisodeFeedRow<MenuContent: View>: View {
    let title: String
    let summary: String?
    let pubDate: Date?
    let storageSize: String?
    let durationMs: Int?
    let artworkURL: String?
    let playbackStatus: PlaybackStatus?
    let isPodcastDetail: Bool
    let isCompleted: Bool
    let playEnabled: Bool
    let progressLabel: String?
    let download: EpisodeDownloadIndicator?
    let onPlay: () -> Void
    let onOpen: (() -> Void)?
    @ViewBuilder let menu: () -> MenuContent

    init(
        title: String,
        summary: String? = nil,
        pubDate: Date? = nil,
        storageSize: String? = nil,
        durationMs: Int? = nil,
        artworkURL: String? = nil,
        playbackStatus: PlaybackStatus? = nil,
        isPodcastDetail: Bool = false,
        isCompleted: Bool = false,
        playEnabled: Bool = true,
        progressLabel: String? = nil,
        download: EpisodeDownloadIndicator? = nil,
        onPlay: @escaping () -> Void,
        onOpen: (() -> Void)? = nil,
        @ViewBuilder menu: @escaping () -> MenuContent
    ) {
        self.title = title
        self.summary = summary
        self.pubDate = pubDate
        self.storageSize = storageSize
        self.durationMs = durationMs
        self.artworkURL = artworkURL
        self.playbackStatus = playbackStatus
        self.isPodcastDetail = isPodcastDetail
        self.isCompleted = isCompleted
        self.playEnabled = playEnabled
        self.progressLabel = progressLabel
        self.download = download
        self.onPlay = onPlay
        self.onOpen = onOpen
        self.menu = menu
    }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            if !isPodcastDetail || artworkURL != nil {
                PodcastArtworkView(urlString: artworkURL, size: 44, cornerRadius: isPodcastDetail ? 4 : 6)
            }

            VStack(alignment: .leading, spacing: 6) {
                VStack(alignment: .leading, spacing: 4) {
                    if let caption = storageSize ?? pubDate.map({ PlaybackFormatting.relativeTime(from: $0) }) {
                        Text(caption)
                            .font(.system(size: 10))
                            .foregroundStyle(.primary.opacity(0.3))
                    }

                    if let onOpen {
                        Button(action: onOpen) {
                            episodeText
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                            .buttonStyle(.plain)
                    } else {
                        episodeText
                    }
                }

                HStack {
                    playPill
                    if let progressLabel {
                        Text(progressLabel)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    if isCompleted, isPodcastDetail {
                        Image(systemName: "checkmark.circle")
                            .foregroundStyle(.secondary)
                            .accessibilityLabel(Text("Played"))
                            .help("Played")
                    }
                    if let download { download }
                    Menu {
                        menu()
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.primary)
                            .frame(width: 22, height: 24, alignment: .trailing)
                            .contentShape(Rectangle())
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .accessibilityLabel(String(localized: "More"))
                    .accessibilityIdentifier("larkfm.episode.more")
                }
            }
        }
        .padding(.vertical, isPodcastDetail || storageSize != nil ? 0 : 4)
        .overlay(alignment: .bottom) {
            if !isPodcastDetail && storageSize == nil {
                Rectangle()
                    .fill(Color.primary.opacity(0.08))
                    .frame(height: 0.5)
                    .padding(.leading, 52)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(displayTitle)
        .accessibilityIdentifier("larkfm.episode.row")
    }

    private var episodeText: some View {
        VStack(alignment: .leading, spacing: 4) {
            titleLabel
            if !displaySummary.isEmpty {
                Text(displaySummary)
                    .font(.system(size: 12))
                    .foregroundStyle(storageSize == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary.opacity(0.42)))
                    .lineSpacing(storageSize == nil ? 0 : 2)
                    .lineLimit(3)
            }
        }
    }

    private var titleLabel: some View {
        Text(displayTitle)
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(.primary)
            .lineLimit(2)
    }

    private var displayTitle: String {
        title.isEmpty ? String(localized: "Untitled") : title
    }

    private var displaySummary: String {
        PlainTextHTML.strip(summary)
    }

    private var playPill: some View {
        Button(action: onPlay) {
            HStack(spacing: 4) {
                switch playbackStatus {
                case .loading, .buffering:
                    ProgressView()
                        .controlSize(.mini)
                        .frame(width: 12, height: 12)
                case .playing:
                    Image(systemName: "pause.fill")
                        .font(.system(size: 10, weight: .semibold))
                case .failed:
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 10, weight: .semibold))
                default:
                    Image(systemName: "play.fill")
                        .font(.system(size: 10, weight: .semibold))
                }
                if let durationMs {
                    Text(isPodcastDetail ? PlaybackFormatting.episodeDurationLabel(durationMs)
                        : PlaybackFormatting.shortDurationLabel(durationMs))
                        .font(.system(size: 12))
                }
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .frame(minHeight: 26)
            .background(Color.primary.opacity(0.10), in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!playEnabled)
        .accessibilityLabel(playbackLabel)
        .accessibilityIdentifier("larkfm.episode.play")
        .help(playbackLabel)
    }

    private var playbackLabel: String {
        switch playbackStatus {
        case .playing, .loading, .buffering: String(localized: "Pause")
        case .failed: String(localized: "Retry Playback")
        case .paused: String(localized: "Resume")
        default: String(localized: "Play")
        }
    }
}


struct EpisodeDownloadIndicator: View {
    let coordinator: DownloadCoordinator?
    let id: String

    var body: some View {
        if coordinator?.assets.contains(where: { $0.id == id && $0.isValid }) == true {
            Image(systemName: "arrow.down.circle.fill")
                .foregroundStyle(.secondary)
                .accessibilityLabel(Text("Downloaded"))
                .help("Downloaded")
        } else if let job = coordinator?.jobs.first(where: { $0.id == id }) {
            switch job.status {
            case .pending:
                Image(systemName: "clock.arrow.circlepath")
                    .accessibilityLabel(Text("Download Queued"))
            case .downloading:
                ProgressView(value: job.progress)
                    .progressViewStyle(.circular)
                    .controlSize(.small)
                    .accessibilityLabel(Text("Downloading"))
                    .accessibilityValue(Text(job.progress, format: .percent.precision(.fractionLength(0))))
            case .paused:
                Image(systemName: "pause.circle")
                    .accessibilityLabel(Text("Download Paused"))
            case .failed:
                Image(systemName: "exclamationmark.circle")
                    .accessibilityLabel(Text("Download Failed"))
            case .completed:
                EmptyView()
            }
        }
    }
}

struct CopyEpisodeLinkButton: View {
    let link: String?

    var body: some View {
        #if os(macOS)
        if let link, let url = URL(string: link), url.host != nil,
           url.scheme == "http" || url.scheme == "https" {
            Button("Copy Episode Link") { MacClipboard.copy(url.absoluteString) }
        }
        #endif
    }
}
