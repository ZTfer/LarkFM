import LarkFMCore
import SwiftUI

struct EpisodeDetailView: View {
    let episode: EpisodeSnapshot
    let podcastTitle: String?
    let artworkURL: String?
    let onOpenPodcast: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                if let pubDate = episode.pubDate {
                    Text(PlaybackFormatting.relativeTime(from: pubDate, full: true))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }

                Text(displayTitle)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)

                if let podcastTitle, !podcastTitle.isEmpty {
                    Button(action: onOpenPodcast) {
                        HStack(spacing: 8) {
                            PodcastArtworkView(urlString: artworkURL, size: 28, cornerRadius: 6)
                            Text(podcastTitle)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(String(localized: "Open \(podcastTitle)"))
                }

                showNotes

                if let url = episodeLink {
                    linkCard(url)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 96)
            .frame(maxWidth: 640, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollContentBackground(.hidden)
    }

    private var displayTitle: String {
        episode.title.isEmpty ? String(localized: "Untitled") : episode.title
    }

    private var episodeLink: URL? {
        guard let raw = episode.link, let url = URL(string: raw),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https"
        else { return nil }
        return url
    }

    @ViewBuilder
    private var showNotes: some View {
        let blocks = ShowNotesParser.blocks(from: episode.summary)
        if blocks.isEmpty {
            Text("No description", comment: "Episode detail empty summary")
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                    showNoteBlock(block)
                }
            }
        }
    }

    @ViewBuilder
    private func showNoteBlock(_ block: ShowNoteBlock) -> some View {
        switch block {
        case .paragraph(let text):
            Text(text)
                .font(.system(size: 14))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        case .orderedList(let items):
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                    Text("\(index + 1). \(item)")
                        .font(.system(size: 14))
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .textSelection(.enabled)
        case .bulletList(let items):
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    Text("• \(item)")
                        .font(.system(size: 14))
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .textSelection(.enabled)
        case .link(let text, let url):
            Link(text, destination: url)
                .font(.system(size: 14))
                .foregroundStyle(Color.blue)
        case .image(let url):
            AsyncImage(url: url) { phase in
                switch phase {
                case .success(let image):
                    image
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                case .empty:
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                default:
                    Color.primary.opacity(0.05)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 187)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .accessibilityLabel(String(localized: "Episode image"))
        }
    }

    private func linkCard(_ url: URL) -> some View {
        Link(destination: url) {
            HStack(spacing: 12) {
                PodcastArtworkView(urlString: artworkURL, size: 48, cornerRadius: 10)
                VStack(alignment: .leading, spacing: 4) {
                    Text(cardTitle(for: url))
                        .font(.system(size: 12))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(url.absoluteString)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(8)
            .background(.background, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: "Open link"))
        .padding(.top, 4)
    }

    private func cardTitle(for url: URL) -> String {
        if let host = url.host()?.replacingOccurrences(of: "www.", with: ""), !host.isEmpty {
            return host
        }
        return podcastTitle ?? url.absoluteString
    }
}
