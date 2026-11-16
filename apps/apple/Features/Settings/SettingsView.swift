import LarkFMCore
import LarkFMInfrastructure
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @Bindable var services: ApplicationServices
    @State private var refreshInterval: RefreshInterval = RefreshSettings.load()
    @State private var continuousPlay = PlaybackSettings.continuousPlay()
    @State private var skipBack = PlaybackSettings.skipBackSeconds()
    @State private var skipForward = PlaybackSettings.skipForwardSeconds()
    @State private var rate = PlaybackSettings.preferredRate()
    @State private var autoDownloadDefault = AutoDownloadSettings.enabled()
    @State private var autoDownloadLimit = AutoDownloadSettings.limit()
    @State private var diagnosticsText = ""
    @State private var showDiagnostics = false
    @State private var showOPMLImport = false
    @State private var opmlExportData: Data?
    @State private var showOPMLExporter = false
    @State private var opmlExportMessage: String?

    var body: some View {
        settingsContent
            .sheet(isPresented: $showDiagnostics) {
                NavigationStack {
                    ScrollView {
                        Text(diagnosticsText)
                            .font(.body.monospaced())
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding()
                    }
                    .navigationTitle("Diagnostics")
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Close") { showDiagnostics = false }
                        }
                    }
                }
                .frame(minWidth: 420, minHeight: 320)
            }
            .sheet(isPresented: $showOPMLImport) {
                OPMLImportView(services: services)
            }
            .fileExporter(
                isPresented: $showOPMLExporter,
                document: opmlExportData.map(OPMLFileDocument.init),
                contentType: .xml,
                defaultFilename: "larkfm-subscriptions"
            ) { result in
                switch result {
                case .success:
                    opmlExportMessage = "OPML exported."
                case .failure(let error):
                    opmlExportMessage = String(describing: error)
                }
            }
    }

    @ViewBuilder
    private var settingsContent: some View {
        #if os(macOS)
        TabView {
            Form {
                librarySection
                refreshSection
                appearanceSection
            }
            .formStyle(.grouped)
            .tabItem {
                Label("General", systemImage: "gearshape")
            }

            Form {
                playbackSection
            }
            .formStyle(.grouped)
            .tabItem {
                Label("Playback", systemImage: "play.circle")
            }

            Form {
                downloadsSection
            }
            .formStyle(.grouped)
            .tabItem {
                Label("Downloads", systemImage: "arrow.down.circle")
            }

            Form {
                diagnosticsSection
            }
            .formStyle(.grouped)
            .tabItem {
                Label("Diagnostics", systemImage: "stethoscope")
            }
        }
        .scenePadding()
        .frame(minWidth: 480, idealWidth: 520, minHeight: 280, idealHeight: 360)
        #else
        Form {
            librarySection
            refreshSection
            playbackSection
            downloadsSection
            appearanceSection
            diagnosticsSection
        }
        .navigationTitle("Settings")
        #endif
    }

    @ViewBuilder
    private var librarySection: some View {
        Section("Library") {
            Button("Import OPML…") { showOPMLImport = true }
            Button("Export OPML…") {
                Task { await prepareOPMLExport() }
            }
            if let opmlExportMessage {
                Text(opmlExportMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var refreshSection: some View {
        Section("Refresh") {
            Picker("Interval", selection: $refreshInterval) {
                Text("Off").tag(RefreshInterval.off)
                Text("30 minutes").tag(RefreshInterval.minutes30)
                Text("1 hour").tag(RefreshInterval.minutes60)
                Text("2 hours").tag(RefreshInterval.minutes120)
                Text("6 hours").tag(RefreshInterval.minutes360)
            }
            .onChange(of: refreshInterval) { _, value in
                services.refreshCoordinator?.setInterval(value)
            }
        }
    }

    @ViewBuilder
    private var playbackSection: some View {
        Section("Playback") {
            Toggle("Continuous play", isOn: $continuousPlay)
                .onChange(of: continuousPlay) { _, value in
                    services.playback?.continuousPlay = value
                    PlaybackSettings.setContinuousPlay(value)
                }
            Picker("Skip back", selection: $skipBack) {
                ForEach(SkipIntervalOption.allCases, id: \.rawValue) { option in
                    Text("\(option.rawValue)s").tag(option.rawValue)
                }
            }
            .onChange(of: skipBack) { _, value in
                PlaybackSettings.setSkipBackSeconds(value)
            }
            Picker("Skip forward", selection: $skipForward) {
                ForEach(SkipIntervalOption.allCases, id: \.rawValue) { option in
                    Text("\(option.rawValue)s").tag(option.rawValue)
                }
            }
            .onChange(of: skipForward) { _, value in
                PlaybackSettings.setSkipForwardSeconds(value)
            }
            Picker("Default rate", selection: $rate) {
                ForEach(PlaybackRateOption.allCases, id: \.rawValue) { option in
                    Text(String(format: "%.2gx", option.rawValue)).tag(option.rawValue)
                }
            }
            .onChange(of: rate) { _, value in
                services.playback?.setRate(value)
                PlaybackSettings.setPreferredRate(value)
            }
        }
    }

    @ViewBuilder
    private var downloadsSection: some View {
        Section("Downloads") {
            Toggle("Default auto-download for new subscriptions", isOn: $autoDownloadDefault)
                .onChange(of: autoDownloadDefault) { _, value in
                    AutoDownloadSettings.setEnabled(value)
                }
            Picker("Default auto-download limit", selection: $autoDownloadLimit) {
                ForEach(AutoDownloadLimit.allCases, id: \.rawValue) { limit in
                    Text("Latest \(limit.rawValue)").tag(limit)
                }
            }
            .onChange(of: autoDownloadLimit) { _, value in
                AutoDownloadSettings.setLimit(value)
            }
            Text("Per-podcast auto-download can be changed from the podcast header.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var appearanceSection: some View {
        Section("Appearance") {
            Text("Follows system appearance.")
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var diagnosticsSection: some View {
        Section("Diagnostics") {
            Button("Export Diagnostics…") {
                diagnosticsText = services.exportDiagnostics()
                showDiagnostics = true
            }
        }
    }

    private func prepareOPMLExport() async {
        guard let repository = services.subscriptionRepository else {
            opmlExportMessage = "Library is not ready."
            return
        }
        do {
            opmlExportData = try await OPMLImportService(repository: repository).exportActiveSubscriptions()
            showOPMLExporter = true
        } catch {
            opmlExportMessage = String(describing: error)
        }
    }
}

private struct OPMLFileDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.xml] }

    var data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
