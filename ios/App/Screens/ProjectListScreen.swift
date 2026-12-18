import CaptureCore
import CaptureModels
import SwiftUI
import VisitFlow

/// C-02 Projects from Design Hub (through our server), with "Ready offline" per project. Offline, it lists the
/// projects downloaded to this iPad. A visit can also start from an address with no project.
struct ProjectListScreen: View {
    @Bindable var app: AppModel
    @State private var rows: [ProjectRow] = []
    @State private var message: String?
    @State private var loading = false
    @State private var showAddressStart = false
    @State private var search = ""
    @State private var askMobileData = false

    var body: some View {
        NavigationStack {
            List {
                if let message { Section { Text(message).font(.callout).foregroundStyle(.secondary) } }
                if let done = app.lastSyncMessage {
                    Section {
                        HStack(alignment: .top) {
                            Label(done, systemImage: "checkmark.icloud").font(.callout)
                            Spacer()
                            Button { app.lastSyncMessage = nil } label: { Image(systemName: "xmark") }
                                .buttonStyle(.borderless).accessibilityLabel("Close")
                        }
                    }
                }
                // C-02b: background downloads on Wi-Fi.
                let busy = app.syncStatus.values.filter { if case .downloading = $0 { return true }; return false }.count
                if busy > 0 {
                    Section {
                        Label("Getting your projects ready for offline use…", systemImage: "arrow.down.circle")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
                let shown = rows.filter { $0.matches(search) }
                Section {
                    if !loading && rows.isEmpty {
                        Text("No projects yet. Pull down to refresh when you have a connection, or start a visit from "
                             + "an address below.").font(.callout).foregroundStyle(.secondary)
                    } else if shown.isEmpty && !search.isEmpty {
                        Text("No project matches \"\(search)\". Try the street name or number.").font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(shown) { row in
                        NavigationLink(value: row.projectNumber) {
                            VStack(alignment: .leading, spacing: 4) {
                                // UX-S18: the street address leads; the project number is a detail.
                                HStack(alignment: .firstTextBaseline) {
                                    Text(row.headline).font(.headline)
                                    if row.isFinished {
                                        Text("Finished").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                            .padding(.horizontal, 6).padding(.vertical, 2)
                                            .background(Color(.systemGray5), in: Capsule())
                                    }
                                }
                                Text(row.scopeSummary).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                                // The offline status ("Download failed: ...") can be long: under the job type when
                                // the two don't fit on one line.
                                ViewThatFits(in: .horizontal) {
                                    HStack {
                                        Text(detail(row)).font(.callout)
                                        Spacer()
                                        offlineLabel(row)
                                    }
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(detail(row)).font(.callout)
                                        offlineLabel(row)
                                    }
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }
                Section {
                    Button { showAddressStart = true } label: {
                        Label("Start a visit from an address (no project yet)", systemImage: "mappin.and.ellipse")
                    }
                }
            }
            .navigationTitle("Projects")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { downloadAll() } label: { Label("Download all", systemImage: "arrow.down.circle") }
                        .labelStyle(.titleAndIcon)
                        .disabled(!app.syncStatus.isEmpty)
                }
            }
            .confirmationDialog("You're on mobile data", isPresented: $askMobileData, titleVisibility: .visible) {
                Button("Download all anyway") { app.syncProjects(all: true) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Drawings can be large. On Wi-Fi they download by themselves.")
            }
            .searchable(text: $search, prompt: "Street, number or project")
            .navigationDestination(for: String.self) { pn in
                ProjectDetailScreen(app: app, projectNumber: pn,
                                    summary: rows.first { $0.projectNumber == pn }) { await reload() }
            }
            .refreshable { await reload() }
            .overlay { if loading && rows.isEmpty { ProgressView("Loading your projects…") } }
            .task { await reload() }
            .onChange(of: app.syncRevision) {
                rows = rows.map { r in var r = r; r.offline = app.cache.status(r.projectNumber); return r }
            }
            .sheet(isPresented: $showAddressStart) { StartFromAddressSheet(app: app) }
        }
    }

    /// Every active project: new ones, missing drawings and updates. Finished projects are skipped.
    private func downloadAll() {
        app.lastSyncMessage = nil
        if app.network.isOnline && !app.network.isUnmetered { askMobileData = true } else { app.syncProjects(all: true) }
    }

    private func detail(_ row: ProjectRow) -> String {
        "\(row.typeLine) · Project \(row.projectNumber)"
    }

    private func offlineLabel(_ row: ProjectRow) -> some View {
        let s = app.syncStatus[row.projectNumber] ?? row.offline
        return Label(s.label, systemImage: OfflineLook.icon(s))
            .font(.callout.weight(.semibold))
            .foregroundStyle(OfflineLook.color(s))
    }

    private func reload() async {
        loading = true
        let model = ProjectListModel(api: app.api, cache: app.cache, log: app.deps.log)
        rows = model.rows
        await model.refresh()
        rows = model.rows
        message = model.message
        loading = false
        app.syncProjects()
    }
}

/// Start a visit on site from a street address. It can be captured and sealed; upload waits until it is linked.
struct StartFromAddressSheet: View {
    let app: AppModel
    @State private var address = ""
    @State private var jobType: JobType = .remodel
    /// The visit type the engineer tapped, or nil to follow the suggestion for the job type.
    @State private var mode: VisitMode?
    @State private var error: String?
    @State private var storageWarning: String?
    @Environment(\.dismiss) private var dismiss

    private func tryStart() {
        if let w = app.storageWarningBeforeVisit() { storageWarning = w } else { startNow() }
    }

    private func startNow() {
        do {
            try app.startVisit(origin: .address(address), jobType: jobType, projectAddress: nil,
                               mode: mode ?? VisitMode.suggested(for: jobType))
            dismiss()
        } catch { self.error = VisitViewModel.message(error) }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Street address of the property") {
                    TextField("Number and street, city", text: $address, axis: .vertical)
                }
                Section("Job type") {
                    Picker("Job type", selection: $jobType) {
                        ForEach(JobType.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                }
                Section {
                    VisitModeRows(jobType: jobType, selected: mode ?? VisitMode.suggested(for: jobType)) { picked in mode = picked }
                } header: { Text(VisitModes.pickerTitle) } footer: { Text(VisitModes.pickerFooter) }
                Section {
                    Text("This visit is not linked to a Design Hub project yet. You can capture and finish it, but it "
                         + "can't be uploaded until you link it (Visits tab).").font(.callout)
                }
                if let error { Text(error).foregroundStyle(Brand.error) }
                Section {
                    Button("Start visit") { tryStart() }
                        .buttonStyle(.brandPrimary)
                        .disabled(address.trimmingCharacters(in: .whitespaces).count < 5)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                } footer: {
                    if address.trimmingCharacters(in: .whitespaces).count < 5 {
                        Text("Type the street address first (number and street).")
                    }
                }
            }
            .navigationTitle("New visit")
            .alert("Low storage", isPresented: Binding(get: { storageWarning != nil },
                                                       set: { if !$0 { storageWarning = nil } })) {
                Button("Start anyway") { storageWarning = nil; startNow() }
                Button("Cancel", role: .cancel) { storageWarning = nil }
            } message: {
                Text(storageWarning ?? "")
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Start") { tryStart() }
                }
            }
        }
    }
}

/// How a project's offline status looks (list and project screen).
enum OfflineLook {
    static func icon(_ s: OfflineStatus) -> String {
        switch s {
        case .updateAvailable: return "arrow.triangle.2.circlepath.icloud"
        case .downloading: return "arrow.down.circle"
        default: return s.isReady ? "checkmark.icloud" : "icloud.and.arrow.down"
        }
    }
    static func color(_ s: OfflineStatus) -> Color {
        switch s {
        case .updateAvailable: return Brand.warning
        case .downloading: return .secondary
        default: return s.isReady ? Brand.success : .secondary
        }
    }
}
