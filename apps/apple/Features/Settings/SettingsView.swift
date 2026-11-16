import LarkFMCore
import LarkFMInfrastructure
import SwiftUI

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

    var body: some View {
        Form {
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
                }
            }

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

            Section("Appearance") {
                Text("Follows system appearance.")
                    .foregroundStyle(.secondary)
            }

            Section("Diagnostics") {
                Button("Export Diagnostics…") {
                    diagnosticsText = services.exportDiagnostics()
                    showDiagnostics = true
                }
            }
        }
        .navigationTitle("Settings")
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
    }
}
