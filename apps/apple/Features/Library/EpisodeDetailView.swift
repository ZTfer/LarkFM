import LarkFMCore
import SwiftUI

struct EpisodeDetailView<Actions: View>: View {
    let episode: EpisodeSnapshot
    let podcastTitle: String?
    let artworkURL: String?
    let onOpenPodcast: () -> Void
    @ViewBuilder let actions: () -> Actions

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
                    .accessibilityHeading(.h1)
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
                    .accessibilityIdentifier("larkfm.episode.detail.podcast")
                }

                actions()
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
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("larkfm.episode.detail")
    }

    private var displayTitle: String {
        episode.title.isEmpty ? String(localized: "Untitled") : episode.title
    }

    private var episodeLink: URL? {
        episode.link.flatMap { ShowNotesParser.webURL($0) }
    }

    @ViewBuilder
    private var showNotes: some View {
        let blocks = ShowNotesParser.blocks(from: episode.summary, originalURL: episodeLink)
        if blocks.isEmpty {
            Text("No description", comment: "Episode detail empty summary")
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
        } else {
            ShowNoteBlocks(blocks: blocks)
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

private struct ShowNoteBlocks: View {
    let blocks: [ShowNoteBlock]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                content(block)
            }
        }
    }

    @ViewBuilder
    private func content(_ block: ShowNoteBlock) -> some View {
        switch block {
        case .paragraph(let runs):
            ShowNoteText(runs: runs, font: .system(size: 14))
        case .heading(let level, let runs):
            ShowNoteText(runs: runs, font: .system(size: level <= 2 ? 16 : 14, weight: .semibold))
                .accessibilityHeading(headingLevel(level))
        case .quote(let blocks):
            ShowNoteBlocks(blocks: blocks)
                .padding(.leading, 12)
                .overlay(alignment: .leading) {
                    Rectangle()
                        .fill(.quaternary)
                        .frame(width: 2)
                        .accessibilityHidden(true)
                }
        case .list(let ordered, let items):
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                    HStack(alignment: .top, spacing: 6) {
                        Text(ordered ? "\(index + 1)." : "•")
                            .font(.system(size: 14))
                            .accessibilityHidden(!ordered)
                        ShowNoteBlocks(blocks: item)
                    }
                }
            }
        case .image(let url, let alt):
            AsyncImage(url: url) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().scaledToFit()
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
            .accessibilityLabel(alt ?? String(localized: "Episode image"))
        }
    }

    private func headingLevel(_ level: Int) -> AccessibilityHeadingLevel {
        // The episode title is the first-level heading.
        switch level {
        case 1: .h2
        case 2: .h3
        case 3: .h4
        case 4: .h5
        default: .h6
        }
    }
}

private struct ShowNoteText: View {
    let runs: [ShowNoteInline]
    let font: Font

    @Environment(\.openURL) private var openURL
    @FocusState private var isFocused: Bool
    @State private var selectedLink = 0

    var body: some View {
        let links = linksInOrder
        let selected = isFocused && links.indices.contains(selectedLink) ? links[selectedLink] : nil
        Text(attributedText(highlighting: selected))
            .font(font)
            .foregroundStyle(.primary)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
            .focusable(!links.isEmpty)
            .focused($isFocused)
            .onKeyPress(.leftArrow) { moveSelection(by: -1, count: links.count) }
            .onKeyPress(.rightArrow) { moveSelection(by: 1, count: links.count) }
            .onKeyPress(.return) {
                guard let selected else { return .ignored }
                openURL(selected)
                return .handled
            }
            .accessibilityHint(links.isEmpty ? Text("") : Text("Use the arrow keys to choose a link and Return to open it."))
    }

    private var linksInOrder: [URL] {
        var visited: Set<URL> = []
        return runs.compactMap(\.link).filter { visited.insert($0).inserted }
    }

    private func moveSelection(by step: Int, count: Int) -> KeyPress.Result {
        guard isFocused, count > 1 else { return .ignored }
        selectedLink = (min(selectedLink, count - 1) + step + count) % count
        return .handled
    }

    private func attributedText(highlighting selected: URL?) -> AttributedString {
        var text = AttributedString()
        for run in runs {
            var part = AttributedString(run.text)
            var intent: InlinePresentationIntent = []
            if run.bold { intent.insert(.stronglyEmphasized) }
            if run.italic { intent.insert(.emphasized) }
            part.inlinePresentationIntent = intent
            if let link = run.link {
                part.link = link
                if link == selected { part.backgroundColor = Color.accentColor.opacity(0.2) }
            }
            text.append(part)
        }
        return text
    }
}
