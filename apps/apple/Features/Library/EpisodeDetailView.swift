import LarkFMCore
import LarkFMInfrastructure
import SwiftUI

struct EpisodeDetailView: View {
    @Environment(\.dismiss) private var dismiss
    let episode: EpisodeSnapshot
    let services: ApplicationServices

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(episode.title.isEmpty ? String(localized: "Untitled") : episode.title)
                        .font(.title2.bold())
                    HStack(spacing: 12) {
                        if let date = episode.pubDate {
                            Text(date.formatted(date: .abbreviated, time: .omitted))
                        }
                        if let ms = episode.durationMs {
                            Text(Self.durationLabel(ms))
                        }
                    }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                    let summary = PlainTextHTML.strip(episode.summary)
                    if !summary.isEmpty {
                        Text(summary)
                            .font(.body)
                            .textSelection(.enabled)
                    } else {
                        Text("No description", comment: "Episode detail empty summary")
                            .foregroundStyle(.secondary)
                    }

                    HStack(spacing: 12) {
                        Button {
                            Task {
                                await services.playEpisode(episode)
                                dismiss()
                            }
                        } label: {
                            Label("Play", systemImage: "play.fill")
                        }
                        .keyboardShortcut(.defaultAction)
                        .disabled(episode.enclosureURL == nil)
                        .accessibilityLabel(Text("Play"))

                        Button {
                            Task { await services.playNext(episode) }
                        } label: {
                            Label("Play Next", systemImage: "text.insert")
                        }
                        .accessibilityLabel(Text("Play Next"))

                        Button {
                            Task { await services.addToEnd(episode) }
                        } label: {
                            Label("Add to End", systemImage: "text.append")
                        }

                        Button {
                            Task { await services.download(episode) }
                        } label: {
                            Label("Download", systemImage: "arrow.down.circle")
                        }

                        Button {
                            Task { await services.toggleFavorite(episode) }
                        } label: {
                            Label("Favorite", systemImage: "star")
                        }
                    }
                    .buttonStyle(.bordered)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
            }
            .navigationTitle("Episode")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
        .frame(minWidth: 420, minHeight: 360)
    }

    static func durationLabel(_ ms: Int) -> String {
        let total = ms / 1000
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
        return String(format: "%d:%02d", m, s)
    }
}
