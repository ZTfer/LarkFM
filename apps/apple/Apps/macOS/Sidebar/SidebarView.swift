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
                item("Queue", systemImage: "music.note.list", destination: .queue)
                SidebarItem(
                    title: "Library",
                    systemImage: "square.grid.2x2",
                    isSelected: selection == .library,
                    accessory: .init(title: "Add Podcast", systemImage: "plus", action: onAddPodcast)
                ) {
                    onSelect(.library)
                }
                item("Storage", systemImage: "externaldrive", destination: .downloads)
                item("Favorite", systemImage: "star", destination: .favorites)
            }

            VStack(spacing: 4) {
                item("Continue Listening", systemImage: "play.circle", destination: .continueListening)
                item("History", systemImage: "clock", destination: .history)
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
    }

    private func item(_ title: LocalizedStringKey, systemImage: String, destination: LibrarySidebarSelection) -> some View {
        SidebarItem(title: title, systemImage: systemImage, isSelected: selection == destination) {
            onSelect(destination)
        }
    }
}
