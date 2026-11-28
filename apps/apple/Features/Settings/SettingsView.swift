import LarkFMCore
import LarkFMInfrastructure
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @Bindable var services: ApplicationServices
    var onGoogleSignIn: (() async throws -> Void)? = nil
    @State private var pauseOnRestrictedNetwork = RefreshSettings.pauseOnRestrictedNetwork()
    @State private var backgroundRefresh = RefreshSettings.backgroundEnabled()
    @State private var refreshInterval: RefreshInterval = RefreshSettings.load()
    @State private var continuousPlay = PlaybackSettings.continuousPlay()
    @State private var autoPlayUnplayed = PlaybackSettings.autoPlayUnplayed()
    @State private var skipBack = PlaybackSettings.skipBackSeconds()
    @State private var skipForward = PlaybackSettings.skipForwardSeconds()
    @State private var rate = PlaybackSettings.preferredRate()
    @State private var autoDownloadDefault = AutoDownloadSettings.enabled()
    @State private var autoDownloadLimit = AutoDownloadSettings.limit()
    @State private var downloadOnFavorite = DownloadPreferenceSettings.downloadOnFavorite()
    @State private var removePlayedDownloads = DownloadPreferenceSettings.removePlayedDownloads()
    @State private var diagnosticsText = ""
    @State private var showDiagnostics = false
    @State private var showOPMLImport = false
    @State private var opmlExportData: Data?
    @State private var showOPMLExporter = false
    @State private var opmlExportMessage: String?
    @State private var authEmail = ""
    @State private var authPassword = ""
    @State private var accountMessage: String?
    @State private var lastSyncDisplay: String?
    @State private var supabaseURL = SupabaseConfig.load().url
    @State private var supabaseAnonKey = SupabaseConfig.load().anonKey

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
                    opmlExportMessage = String(localized: "OPML exported.")
                case .failure(let error):
                    opmlExportMessage = UserFacingText.error(error)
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
                if !services.cloudAccountsEnabled { diagnosticsSection }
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

            if services.cloudAccountsEnabled {
                Form {
                    accountSection
                    diagnosticsSection
                }
                .formStyle(.grouped)
                .tabItem {
                    Label("Account", systemImage: "person.crop.circle")
                }
            }
        }
        .scenePadding()
        .frame(minWidth: 480, idealWidth: 520, minHeight: 280, idealHeight: 360)
        .task(id: services.syncRevision) { await refreshAccountStatus() }
        #else
        Form {
            librarySection
            refreshSection
            playbackSection
            downloadsSection
            appearanceSection
            accountSection
            diagnosticsSection
        }
        .navigationTitle("Settings")
        .task(id: services.syncRevision) { await refreshAccountStatus() }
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
                Text("3 hours").tag(RefreshInterval.minutes180)
                Text("6 hours").tag(RefreshInterval.minutes360)
                Text("12 hours").tag(RefreshInterval.minutes720)
                Text("24 hours").tag(RefreshInterval.minutes1440)
            }
            .onChange(of: refreshInterval) { _, value in
                RefreshSettings.save(value)
                services.refreshCoordinator?.setInterval(value)
            }
            Toggle("Background Refresh", isOn: $backgroundRefresh)
                .onChange(of: backgroundRefresh) { _, enabled in
                    RefreshSettings.setBackgroundEnabled(enabled)
                    services.refreshCoordinator?.setBackgroundEnabled(enabled)
                }
            Toggle("Pause Background Refresh on Metered or Low Data Networks", isOn: $pauseOnRestrictedNetwork)
                .onChange(of: pauseOnRestrictedNetwork) { _, enabled in
                    RefreshSettings.setPauseOnRestrictedNetwork(enabled)
                    services.refreshCoordinator?.setPauseOnRestrictedNetwork(enabled)
                }
                .disabled(!backgroundRefresh)
        }
    }

    @ViewBuilder
    private var playbackSection: some View {
        Section("Playback") {
            Toggle("Play the queue continuously", isOn: $continuousPlay)
                .onChange(of: continuousPlay) { _, value in
                    services.playback?.continuousPlay = value
                    PlaybackSettings.setContinuousPlay(value)
                }
            Toggle("Play latest unplayed episodes after the queue", isOn: $autoPlayUnplayed)
                .disabled(!continuousPlay)
                .onChange(of: autoPlayUnplayed) { _, value in
                    PlaybackSettings.setAutoPlayUnplayed(value)
                    services.playback?.autoPlayUnplayed = value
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
                    Text(limit.displayLabel).tag(limit)
                }
            }
            .onChange(of: autoDownloadLimit) { _, value in
                AutoDownloadSettings.setLimit(value)
            }
            Toggle("Download when favoriting", isOn: $downloadOnFavorite)
                .onChange(of: downloadOnFavorite) { _, value in
                    DownloadPreferenceSettings.setDownloadOnFavorite(value)
                }
            Toggle("Delete download when marked played", isOn: $removePlayedDownloads)
                .onChange(of: removePlayedDownloads) { _, value in
                    DownloadPreferenceSettings.setRemovePlayedDownloads(value)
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
    private var accountSection: some View {
        Section("Supabase") {
            TextField("Project URL", text: $supabaseURL)
                .textContentType(.URL)
            SecureField("Anon key", text: $supabaseAnonKey)
            Button("Save Cloud Config") {
                let config = SupabaseConfig(url: supabaseURL, anonKey: supabaseAnonKey)
                services.reconfigureAuth(config: config)
                accountMessage = config.isConfigured
                    ? String(localized: "Cloud config saved.")
                    : String(localized: "Config saved but still incomplete / placeholder.")
            }
            .disabled(services.isChangingAccount)
        }
        Section("Account") {
            if services.isChangingAccount {
                ProgressView("Updating Account…")
            } else if !services.authConfigured {
                Text("Enter Supabase URL and anon key above, or set SUPABASE_URL / SUPABASE_ANON_KEY in the environment.")
                    .foregroundStyle(.secondary)
            } else if let session = services.authSession {
                Text("Signed in as \(session.email)")
                if let lastSyncDisplay {
                    Text("Last sync: \(lastSyncDisplay)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Button("Sync Now") {
                    Task {
                        let result = await services.syncNow()
                        accountMessage = String(localized: "Sync: \(UserFacingText.syncStatus(result.status))")
                        await refreshAccountStatus()
                    }
                }
                if let result = services.lastSyncResult {
                    Text(UserFacingText.syncStatus(result.status))
                    if let message = result.error {
                        Text(UserFacingText.message(message)).font(.caption)
                    }
                }
                Button("Sign Out", role: .destructive) {
                    Task {
                        await signOut()
                    }
                }
            } else {
                TextField("Email", text: $authEmail)
                    .textContentType(.username)
                SecureField("Password", text: $authPassword)
                    .textContentType(.password)
                HStack {
                    Button("Sign In") {
                        Task {
                            do {
                                try await services.signInEmail(email: authEmail, password: authPassword)
                                authPassword = ""
                                accountMessage = String(localized: "Signed in")
                                await refreshAccountStatus()
                            } catch {
                                accountMessage = UserFacingText.error(error)
                            }
                        }
                    }
                    .disabled(authEmail.isEmpty || authPassword.isEmpty)
                    Button("Sign Up") {
                        Task {
                            do {
                                try await services.signUpEmail(email: authEmail, password: authPassword)
                                authPassword = ""
                                accountMessage = String(localized: "Signed up")
                                await refreshAccountStatus()
                            } catch {
                                accountMessage = UserFacingText.error(error)
                            }
                        }
                    }
                    .disabled(authEmail.isEmpty || authPassword.isEmpty)
                }
                if let onGoogleSignIn {
                    Button("Continue with Google") {
                        Task {
                            do {
                                try await onGoogleSignIn()
                                accountMessage = String(localized: "Signed in")
                                await refreshAccountStatus()
                            } catch is CancellationError {
                                accountMessage = String(localized: "Google sign-in canceled.")
                            } catch {
                                accountMessage = UserFacingText.error(error)
                            }
                        }
                    }
                }
            }
            if services.hasUnassignedLibrary, services.authSession == nil, !services.isChangingAccount {
                Text("A previous library has no confirmed account. You can open it locally.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button(services.libraryProfileID == "previous" ? "Return to Local Library" : "Open Previous Library") {
                    Task { await services.togglePreviousLibrary() }
                }
            }
            if let accountMessage {
                Text(accountMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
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

    private func signOut() async {
        do {
            try await services.signOut()
            accountMessage = String(localized: "Signed out")
            await refreshAccountStatus()
        } catch {
            accountMessage = UserFacingText.error(error)
        }
    }

    private func refreshAccountStatus() async {
        if let date = await services.lastSyncTime() {
            lastSyncDisplay = date.formatted(date: .abbreviated, time: .shortened)
        } else {
            lastSyncDisplay = nil
        }
    }

    private func prepareOPMLExport() async {
        guard let repository = services.subscriptionRepository else {
            opmlExportMessage = String(localized: "Library is not ready.")
            return
        }
        do {
            opmlExportData = try await OPMLImportService(repository: repository).exportActiveSubscriptions()
            showOPMLExporter = true
        } catch {
            opmlExportMessage = UserFacingText.error(error)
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


extension AutoDownloadLimit {
    var displayLabel: LocalizedStringKey {
        switch self {
        case .one, .two, .three, .five, .ten: "Latest \(rawValue)"
        case .past24Hours: "Past 24 Hours"
        case .past7Days: "Past 7 Days"
        case .past14Days: "Past 14 Days"
        case .past30Days: "Past 30 Days"
        case .all: "All Episodes"
        }
    }
}
