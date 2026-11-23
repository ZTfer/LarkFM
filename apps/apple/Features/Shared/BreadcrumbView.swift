import SwiftUI

/// One step in a toolbar breadcrumb.
///
/// Ancestors that can be jumped back to carry an `action`. The last segment is
/// the current page: it is drawn in the secondary style and is not a button.
struct BreadcrumbSegment: Identifiable {
    let id: String
    let title: String
    var action: (() -> Void)?

    init(id: String, title: String, action: (() -> Void)? = nil) {
        self.id = id
        self.title = title
        self.action = action
    }
}

/// Horizontal breadcrumb used in the macOS content toolbar and the iOS detail toolbar.
struct BreadcrumbView: View {
    let segments: [BreadcrumbSegment]

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(segments.enumerated()), id: \.element.id) { index, segment in
                if index > 0 {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8, weight: .medium))
                        .foregroundStyle(.primary)
                        .accessibilityHidden(true)
                }
                crumb(segment, isCurrent: index == segments.count - 1 && segments.count > 1)
            }
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private func crumb(_ segment: BreadcrumbSegment, isCurrent: Bool) -> some View {
        let title = Text(segment.title)
            .font(.system(size: 13, weight: isCurrent ? .regular : .medium))
            .foregroundStyle(isCurrent ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
            .lineLimit(1)
            .fixedSize(horizontal: !isCurrent, vertical: false)

        if let action = segment.action, !isCurrent {
            Button(action: action) {
                title
            }
            .buttonStyle(.plain)
        } else {
            title
        }
    }
}
