import SwiftUI

struct PodcastArtworkView: View {
    let urlString: String?
    var size: CGFloat = 72
    var cornerRadius: CGFloat = 8

    var body: some View {
        Group {
            if let urlString, let url = URL(string: urlString),
               url.scheme == "http" || url.scheme == "https" {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                    case .failure:
                        placeholder
                    case .empty:
                        ProgressView()
                    @unknown default:
                        placeholder
                    }
                }
            } else {
                placeholder
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .accessibilityHidden(true)
    }

    private var placeholder: some View {
        ZStack {
            Color.secondary.opacity(0.15)
            Image(systemName: "headphones")
                .foregroundStyle(.secondary)
        }
    }
}
