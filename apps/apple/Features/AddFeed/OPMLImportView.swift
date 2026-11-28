import LarkFMCore
import LarkFMInfrastructure
import SwiftUI
import UniformTypeIdentifiers

struct OPMLImportView: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var services: ApplicationServices
    @State private var plan: [OPMLImportPlanItem] = []
    @State private var selected: Set<String> = []
    @State private var errorMessage: String?
    @State private var report: OPMLImportReport?
    @State private var isBusy = false
    @State private var showImporter = false
    @State private var autoDownload = false

    var body: some View {
        NavigationStack {
            Group {
                if let report {
                    resultView(report)
                } else if plan.isEmpty {
                    ContentUnavailableView(
                        "Import OPML",
                        systemImage: "square.and.arrow.down",
                        description: Text("Choose an OPML or XML file listing podcast feed URLs.")
                    )
                } else {
                    List {
                        Toggle("Apply Auto-Download Policy", isOn: $autoDownload)
                        ForEach(plan) { item in
                            Toggle(isOn: Binding(
                                get: { selected.contains(item.id) },
                                set: { on in
                                    if on { selected.insert(item.id) } else { selected.remove(item.id) }
                                }
                            )) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.title.isEmpty ? item.xmlURL : item.title)
                                    Text(item.xmlURL)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    if item.alreadySubscribed {
                                        Text("Already subscribed")
                                            .font(.caption2)
                                            .foregroundStyle(.orange)
                                    }
                                }
                            }
                            .disabled(item.alreadySubscribed)
                        }
                    }
                }
            }
            .navigationTitle("Import OPML")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    if report == nil {
                        Button("Choose File…") { showImporter = true }
                            .disabled(isBusy)
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if report == nil, !plan.isEmpty {
                        Button("Import") {
                            Task { await runImport() }
                        }
                        .disabled(isBusy || selected.isEmpty)
                    }
                }
            }
            .fileImporter(
                isPresented: $showImporter,
                allowedContentTypes: [.xml, .data, UTType(filenameExtension: "opml")].compactMap { $0 },
                allowsMultipleSelection: false
            ) { result in
                Task { await handlePick(result) }
            }
            .overlay {
                if isBusy { ProgressView().controlSize(.large) }
            }
            if let errorMessage {
                Text(errorMessage)
                    .foregroundStyle(.red)
                    .padding()
            }
        }
        .frame(minWidth: 480, minHeight: 420)
    }

    @ViewBuilder
    private func resultView(_ report: OPMLImportReport) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Subscribed: \(report.subscribed)")
            Text("Skipped existing: \(report.skippedExisting)")
            Text("Failed: \(report.failed)")
            if !report.failures.isEmpty {
                List(report.failures, id: \.self) { Text($0).font(.caption) }
            }
            Button("Done") { dismiss() }
                .keyboardShortcut(.defaultAction)
        }
        .padding()
    }

    private func handlePick(_ result: Result<[URL], Error>) async {
        errorMessage = nil
        report = nil
        do {
            let urls = try result.get()
            guard let url = urls.first else { return }
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }
            let data = try Data(contentsOf: url)
            guard let repository = services.subscriptionRepository else {
                errorMessage = String(localized: "Library is not ready.")
                return
            }
            isBusy = true
            defer { isBusy = false }
            let service = OPMLImportService(repository: repository)
            let built = try await service.buildPlan(from: data)
            plan = built
            selected = Set(built.filter { !$0.alreadySubscribed }.map(\.id))
        } catch {
            errorMessage = UserFacingText.error(error)
            plan = []
            selected = []
        }
    }

    private func runImport() async {
        guard let repository = services.subscriptionRepository else { return }
        isBusy = true
        defer { isBusy = false }
        let service = OPMLImportService(repository: repository)
        let toImport = plan.filter { selected.contains($0.id) && !$0.alreadySubscribed }
        let skippedSelected = plan.filter { $0.alreadySubscribed }.count
        let imported = await service.importSelected(toImport) { preview in
            try await services.confirmSubscription(preview, autoDownload: autoDownload)
        }
        report = OPMLImportReport(
            subscribed: imported.subscribed,
            skippedExisting: imported.skippedExisting + skippedSelected,
            failed: imported.failed,
            failures: imported.failures
        )
        services.libraryRevision &+= 1
    }
}
