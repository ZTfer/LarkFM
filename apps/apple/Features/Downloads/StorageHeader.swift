import LarkFMCore
import LarkFMInfrastructure
import SwiftUI

enum StorageMode: Hashable {
    case episodes
    case podcasts
    case podcast(FeedKey)
}

struct StorageHeader: View {
    let audio: Int64
    let artwork: Int64
    let other: Int64
    private var total: Int64 { audio + artwork + other }
    private let audioColor = Color(red: 0, green: 200 / 255, blue: 179 / 255)
    private let imageColor = Color(red: 0, green: 136 / 255, blue: 1)
    private let otherColor = Color.primary.opacity(0.1)

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(totalLabel)
                .font(.system(size: 20, weight: .medium))
                .frame(height: 24)
                .accessibilityIdentifier("larkfm.storage.total")
            GeometryReader { geometry in
                let scale = geometry.size.width / CGFloat(max(1, total))
                ZStack(alignment: .leading) {
                    Capsule().fill(otherColor)
                    Capsule().fill(imageColor)
                        .frame(width: scale * CGFloat(audio + artwork))
                    Capsule().fill(audioColor)
                        .frame(width: scale * CGFloat(audio))
                }
            }
            .frame(height: 4)
            .accessibilityHidden(true)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) { legends }.fixedSize()
                VStack(alignment: .leading, spacing: 4) { legends }
            }
        }
        .padding(.leading, 3)
        .padding(.trailing, 10)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("larkfm.storage.header")
    }

    @ViewBuilder
    private var legends: some View {
        legend("Audio", id: "audio", color: audioColor, bytes: audio)
        legend("Image", id: "image", color: imageColor, bytes: artwork)
        legend("Others", id: "others", color: otherColor, bytes: other)
    }

    private var totalLabel: AttributedString {
        var label = total.formatted(.byteCount(style: .file, spellsOutZero: false).attributed)
        for run in label.runs {
            if case .unit = run.byteCount {
                label[run.range].font = .system(size: 14, weight: .medium)
            }
        }
        return label
    }

    private func legend(_ title: LocalizedStringKey, id: String, color: Color, bytes: Int64) -> some View {
        let value = bytes.formatted(.byteCount(style: .file, spellsOutZero: false))
        return HStack(spacing: 4) {
            Rectangle().fill(color).frame(width: 8, height: 8)
            Text(title)
            Text(value).monospacedDigit().foregroundStyle(.secondary)
        }
        .font(.caption)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(title))
        .accessibilityValue(value)
        .accessibilityIdentifier("larkfm.storage.legend.\(id)")
    }
}

struct StorageModePicker: View {
    @Binding var mode: StorageMode
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 4) {
            segment(.episodes, symbol: "list.bullet", title: "Episodes")
            segment(.podcasts, symbol: "square.grid.2x2", title: "Podcasts")
        }
        .padding(2)
        .background(Color.secondary.opacity(0.12), in: Capsule())
    }

    private func segment(_ option: StorageMode, symbol: String, title: LocalizedStringKey) -> some View {
        Button { mode = option } label: {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .frame(width: 27, height: 20)
                .background {
                    if mode == option {
                        Capsule()
                            .fill(colorScheme == .dark ? Color.white.opacity(0.2) : Color.white)
                            .shadow(color: .black.opacity(0.06), radius: 5, y: 2)
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(title))
        .accessibilityIdentifier(option == .episodes ? "larkfm.storage.mode.episodes" : "larkfm.storage.mode.podcasts")
        .accessibilityAddTraits(mode == option ? .isSelected : [])
        .help(Text(title))
    }
}
