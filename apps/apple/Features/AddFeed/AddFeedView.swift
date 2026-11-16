import LarkFMCore
import LarkFMInfrastructure
import SwiftUI

struct AddFeedView: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var services: ApplicationServices
    @State private var model: AddFeedModel
    @State private var tab: Tab = .rss
    @State private var showOPML = false
    @State private var showDirectory = false

    enum Tab: Hashable {
        case rss
        case more
    }

    init(services: ApplicationServices) {
        self.services = services
        _model = State(initialValue: AddFeedModel(services: services))
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("", selection: $tab) {
                    Text("RSS URL").tag(Tab.rss)
                    Text("More").tag(Tab.more)
                }
                .pickerStyle(.segmented)
                .padding()

                Group {
                    switch tab {
                    case .rss:
                        rssContent
                    case .more:
                        moreContent
                    }
                }
            }
            .navigationTitle("Add Podcast")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .padding(.bottom)
            .frame(minWidth: 440, minHeight: 400)
            .sheet(isPresented: $showOPML) {
                OPMLImportView(services: services)
            }
            .sheet(isPresented: $showDirectory) {
                DirectorySearchView(services: services)
            }
        }
    }

    @ViewBuilder
    private var moreContent: some View {
        Form {
            Section {
                Button("Directory Search") { showDirectory = true }
                Button("Import OPML…") { showOPML = true }
            } footer: {
                Text("Directory search uses the Apple Podcasts catalog. Local library search stays in the sidebar.")
            }
        }
    }

    @ViewBuilder
    private var rssContent: some View {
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
        .padding(.horizontal)
    }

    @ViewBuilder
    private var inputForm: some View {
        Form {
            TextField("RSS URL", text: $model.rawURL)
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel(Text("RSS URL"))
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
                HStack(alignment: .top, spacing: 12) {
                    PodcastArtworkView(urlString: preview.parsed.artworkURL, size: 64)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(preview.parsed.title)
                            .font(.title2.bold())
                        if let author = preview.parsed.author {
                            Text(author)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                let summary = PlainTextHTML.strip(preview.parsed.summary)
                if !summary.isEmpty {
                    Text(summary)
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
                        .accessibilityLabel(Text("Subscribe"))
                    }
                }
            }
        }
    }
}
