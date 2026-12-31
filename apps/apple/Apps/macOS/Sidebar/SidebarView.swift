import SwiftUI

struct SidebarView: View {
    let selection: LibrarySidebarSelection?
    let onSelect: (LibrarySidebarSelection) -> Void
    let onAddPodcast: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Color.clear
                .frame(height: MacShellMetrics.headerHeight)
                .accessibilityHidden(true)

            VStack(spacing: 4) {
                item("Queue", systemImage: "music.note.list", destination: .queue, identifier: "larkfm.sidebar.queue")
                SidebarItem(
                    title: "Library",
                    systemImage: "square.grid.2x2",
                    isSelected: selection == .library,
                    accessory: .init(title: "Add Podcast", systemImage: "plus", action: onAddPodcast)
                ) {
                    onSelect(.library)
                }
                .accessibilityIdentifier("larkfm.sidebar.library")
                item("Storage", systemImage: "externaldrive", destination: .downloads, identifier: "larkfm.sidebar.storage")
                item("Favorite", systemImage: "star", destination: .favorites, identifier: "larkfm.sidebar.favorites")
            }

            VStack(spacing: 4) {
                item("Continue Listening", systemImage: "play.circle", destination: .continueListening, identifier: "larkfm.sidebar.continue")
                item("History", systemImage: "clock", destination: .history, identifier: "larkfm.sidebar.history")
            }
            .padding(.top, 12)

            Spacer(minLength: 0)

            SettingsLink {
                SidebarItemLabel("Settings", systemImage: "gearshape")
            }
            .buttonStyle(.plain)
            .padding(.bottom, 12)
        }
        .padding(.horizontal, 8)
        .frame(width: 200)
        .frame(maxHeight: .infinity)
        .background(Color.primary.opacity(0.05))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("larkfm.sidebar.root")
    }

    private func item(
        _ title: LocalizedStringKey, systemImage: String, destination: LibrarySidebarSelection, identifier: String
    ) -> some View {
        SidebarItem(title: title, systemImage: systemImage, isSelected: selection == destination) {
            onSelect(destination)
        }
        .accessibilityIdentifier(identifier)
    }
}
