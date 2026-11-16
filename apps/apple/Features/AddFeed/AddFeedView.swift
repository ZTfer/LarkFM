import LarkFMCore
import LarkFMInfrastructure
import SwiftUI

struct AddFeedView: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var services: ApplicationServices
    @State private var model: AddFeedModel

    init(services: ApplicationServices) {
        self.services = services
        _model = State(initialValue: AddFeedModel(services: services))
    }

    var body: some View {
        NavigationStack {
            Group {
                switch model.phase {
                case .input, .loading, .failed:
                    inputForm
                case .preview, .confirming:
                    previewForm
                case .done(let already):
                    ContentUnavailableView(
                        already ? "Already Subscribed" : "Subscribed",
                        systemImage: "checkmark.circle",
                        description: Text(
                            already
                                ? "This feed was already in your library. Episodes were refreshed."
                                : "The podcast was added to your library."
                        )
                    )
                }
            }
            .navigationTitle("Add Podcast")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .padding()
            .frame(minWidth: 420, minHeight: 360)
        }
    }

    @ViewBuilder
    private var inputForm: some View {
        Form {
            TextField("RSS URL", text: $model.rawURL)
                .textFieldStyle(.roundedBorder)
            if case .failed(let message) = model.phase {
                Text(message)
                    .foregroundStyle(.red)
            }
            HStack {
                Spacer()
                if case .loading = model.phase {
                    ProgressView()
                } else {
                    Button("Load Preview") {
                        Task { await model.loadPreview() }
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.rawURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    @ViewBuilder
    private var previewForm: some View {
        if let preview = model.preview {
            VStack(alignment: .leading, spacing: 12) {
                Text(preview.parsed.title)
                    .font(.title2.bold())
                if let author = preview.parsed.author {
                    Text(author)
                        .foregroundStyle(.secondary)
                }
                if !preview.parsed.summary.isEmpty {
                    Text(preview.parsed.summary)
                        .lineLimit(6)
                }
                if preview.alreadySubscribed {
                    Text("Already subscribed — confirming will refresh episodes.")
                        .foregroundStyle(.orange)
                }
                Text("\(preview.parsed.episodes.count) episodes")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                List(preview.parsed.episodes.prefix(8), id: \.id) { episode in
                    VStack(alignment: .leading) {
                        Text(episode.title.isEmpty ? "Untitled" : episode.title)
                        if let date = episode.pubDate {
                            Text(date.formatted(date: .abbreviated, time: .omitted))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .frame(minHeight: 160)
                HStack {
                    Button("Back") { model.resetToInput() }
                    Spacer()
                    if case .confirming = model.phase {
                        ProgressView()
                    } else {
                        Button(preview.alreadySubscribed ? "Refresh Subscription" : "Subscribe") {
                            Task { await model.confirm() }
                        }
                        .keyboardShortcut(.defaultAction)
                    }
                }
            }
        }
    }
}
