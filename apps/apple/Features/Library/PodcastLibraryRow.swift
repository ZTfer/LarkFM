import LarkFMCore
import SwiftUI

enum PodcastLibraryMetrics {
    static let artworkSize: CGFloat = 64
    static let contentSpacing: CGFloat = 8
    static var dividerInset: CGFloat { artworkSize + contentSpacing }
}

/// Shared identity block for the library list and podcast detail.
struct PodcastLibraryRow<MenuContent: View>: View {
    let title: String
    let metadata: String?
    let summary: String?
    let artworkURL: String?
    var isUpdating = false
    var onOpen: (() -> Void)?
    @ViewBuilder let menu: () -> MenuContent

    var body: some View {
        Group {
            if let onOpen {
                Button(action: onOpen) { identity }
                    .buttonStyle(.plain)
                    .accessibilityLabel(displayTitle)
                    .accessibilityHint(String(localized: "Opens this podcast"))
                    .accessibilityIdentifier("larkfm.library.podcast")
            } else {
                identity
            }
        }
        .overlay(alignment: .topTrailing) { overflowMenu }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("larkfm.library.podcast.row")
    }

    private var identity: some View {
        HStack(alignment: .top, spacing: PodcastLibraryMetrics.contentSpacing) {
            PodcastArtworkView(
                urlString: artworkURL,
                size: PodcastLibraryMetrics.artworkSize,
                cornerRadius: 8
            )

            VStack(alignment: .leading, spacing: 4) {
                Text(displayTitle)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .padding(.trailing, 24)
                    .accessibilityAddTraits(onOpen == nil ? .isHeader : [])

                if let metadata, !metadata.isEmpty {
                    Text(metadata)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                if !displaySummary.isEmpty {
                    Text(displaySummary)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineSpacing(2)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .frame(minHeight: metadata?.isEmpty == false && !displaySummary.isEmpty ? 75 : 64, alignment: .topLeading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    private var overflowMenu: some View {
        Group {
            if isUpdating {
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 18, height: 18)
                    .accessibilityLabel(Text("Updating Podcast…"))
            } else {
                Menu {
                    menu()
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.primary)
                        .frame(width: 18, height: 18, alignment: .trailing)
                        .contentShape(Rectangle())
                }
                .modifier(PodcastLibraryMenuModifier())
                .accessibilityLabel(Text("Podcast Actions"))
                .accessibilityIdentifier("larkfm.library.podcast.actions")
                .help("Podcast Actions")
            }
        }
    }

    private var displayTitle: String {
        title.isEmpty ? String(localized: "Untitled") : title
    }

    private var displaySummary: String {
        PlainTextHTML.strip(summary)
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}

private struct PodcastLibraryMenuModifier: ViewModifier {
    func body(content: Content) -> some View {
        #if os(macOS)
        content
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        #else
        content
        #endif
    }
}
