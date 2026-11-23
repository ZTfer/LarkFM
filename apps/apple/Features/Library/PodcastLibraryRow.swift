import LarkFMCore
import SwiftUI

enum PodcastLibraryMetrics {
    static let artworkSize: CGFloat = 64
    static let contentSpacing: CGFloat = 8
    static var dividerInset: CGFloat { artworkSize + contentSpacing }
}

/// Library subscription row: 64pt artwork, title with an overflow menu, and a two-line summary.
struct PodcastLibraryRow<MenuContent: View>: View {
    let title: String
    let summary: String?
    let artworkURL: String?
    let onOpen: () -> Void
    @ViewBuilder let menu: () -> MenuContent

    var body: some View {
        HStack(alignment: .top, spacing: PodcastLibraryMetrics.contentSpacing) {
            PodcastArtworkView(
                urlString: artworkURL,
                size: PodcastLibraryMetrics.artworkSize,
                cornerRadius: 8
            )

            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .center, spacing: 8) {
                    Text(displayTitle)
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    overflowMenu
                }

                if !displaySummary.isEmpty {
                    Text(displaySummary)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture(perform: onOpen)
        .accessibilityElement(children: .contain)
        .accessibilityAction(.default, onOpen)
        .accessibilityHint(String(localized: "Opens this podcast"))
    }

    private var overflowMenu: some View {
        Menu {
            menu()
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 15))
                .foregroundStyle(.primary)
                .frame(width: 16, height: 16)
                .contentShape(Rectangle())
        }
        .modifier(PodcastLibraryMenuModifier())
        .accessibilityLabel(String(localized: "More"))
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
