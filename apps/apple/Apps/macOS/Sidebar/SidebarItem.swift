import SwiftUI

struct SidebarItem: View {
    struct Accessory {
        let title: LocalizedStringKey
        let systemImage: String
        let action: () -> Void
    }

    private enum Control: Hashable {
        case item, accessory
    }

    let title: LocalizedStringKey
    let systemImage: String
    let isSelected: Bool
    var accessory: Accessory? = nil
    let action: () -> Void

    @State private var isHovered = false
    @FocusState private var focusedControl: Control?

    private var showsAccessory: Bool {
        isSelected || isHovered || focusedControl != nil
    }

    var body: some View {
        Button(action: action) {
            SidebarItemLabel(title, systemImage: systemImage, iconSpacing: accessory == nil ? 4 : 6)
        }
        .buttonStyle(.plain)
        .focused($focusedControl, equals: .item)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityActions {
            if let accessory, !showsAccessory {
                Button(accessory.title, action: accessory.action)
            }
        }
        .background(isSelected ? Color.primary.opacity(0.06) : .clear, in: Capsule())
        .overlay(alignment: .trailing) {
            if let accessory {
                Button(action: accessory.action) {
                    Image(systemName: accessory.systemImage)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.primary)
                        .accessibilityHidden(true)
                }
                .buttonStyle(SidebarAccessoryButtonStyle())
                .focused($focusedControl, equals: .accessory)
                .help(Text(accessory.title))
                .accessibilityLabel(Text(accessory.title))
                .padding(.trailing, 4)
                .opacity(showsAccessory ? 1 : 0)
                .allowsHitTesting(showsAccessory)
                .accessibilityHidden(!showsAccessory)
            }
        }
        .onHover { isHovered = $0 }
    }
}

struct SidebarItemLabel: View {
    let title: LocalizedStringKey
    let systemImage: String
    var iconSpacing: CGFloat

    init(_ title: LocalizedStringKey, systemImage: String, iconSpacing: CGFloat = 4) {
        self.title = title
        self.systemImage = systemImage
        self.iconSpacing = iconSpacing
    }

    var body: some View {
        HStack(spacing: iconSpacing) {
            Image(systemName: systemImage)
                .frame(width: 16)
                .accessibilityHidden(true)
            Text(title)
                .lineLimit(1)
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(.primary)
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 32)
        .contentShape(Rectangle())
    }
}

private struct SidebarAccessoryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(width: 24, height: 24)
            .background(configuration.isPressed ? Color.primary.opacity(0.08) : .clear, in: Circle())
            .contentShape(Rectangle())
    }
}
