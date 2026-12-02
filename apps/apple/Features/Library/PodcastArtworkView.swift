import LarkFMInfrastructure
import SwiftUI

struct PodcastArtworkView: View {
    let urlString: String?
    var size: CGFloat = 72
    var cornerRadius: CGFloat = 8

    @Environment(\.displayScale) private var displayScale
    @State private var image: CGImage?
    @State private var loadedKey: String?

    var body: some View {
        Group {
            if let image {
                Image(decorative: image, scale: displayScale)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                placeholder
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .accessibilityHidden(true)
        .task(id: loadKey) { await load() }
    }

    private var maxPixelSize: Int {
        max(1, Int((size * displayScale).rounded(.up)))
    }

    private var loadKey: String {
        "\(urlString ?? "")|\(maxPixelSize)"
    }

    private func load() async {
        guard let urlString, let url = URL(string: urlString),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            image = nil
            loadedKey = nil
            return
        }
        if loadedKey != loadKey { image = nil }
        guard let loaded = try? await ArtworkImageLoader.shared.image(
            for: url,
            maxPixelSize: maxPixelSize
        ) else { return }
        guard !Task.isCancelled else { return }
        image = loaded
        loadedKey = loadKey
    }

    private var placeholder: some View {
        ZStack {
            Color.secondary.opacity(0.15)
            Image(systemName: "headphones")
                .foregroundStyle(.secondary)
        }
    }
}
