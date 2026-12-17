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

    var body: some View {
        NavigationStack {
            List {
                if let message { Section { Text(message).foregroundStyle(.secondary) } }
                Section {
                    ForEach(rows) { row in
                        NavigationLink(value: row.projectNumber) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Project \(row.projectNumber)").font(.headline)
                                Text(row.address)
                                Text(row.scopeSummary).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                // B7: the offline status ("Download failed: ...") can be long: under the job type
                                // when the two don't fit on one line.
                                ViewThatFits(in: .horizontal) {
                                    HStack {
                                        Text(row.jobType?.label ?? "Job type not set").font(.caption)
                                        Spacer()
                                        offlineLabel(row)
                                    }
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(row.jobType?.label ?? "Job type not set").font(.caption)
                                        offlineLabel(row)
                                    }
                                }
                            }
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
            .navigationDestination(for: String.self) { pn in
                ProjectDetailScreen(app: app, projectNumber: pn,
                                    summary: rows.first { $0.projectNumber == pn }) { await reload() }
            }
            .refreshable { await reload() }
            .overlay { if loading && rows.isEmpty { ProgressView("Loading projects") } }
            .task { await reload() }
            .sheet(isPresented: $showAddressStart) { StartFromAddressSheet(app: app) }
        }
    }

    private func offlineLabel(_ row: ProjectRow) -> some View {
        Label(row.offline.label, systemImage: row.offline.isReady ? "checkmark.icloud" : "icloud.and.arrow.down")
            .font(.caption.weight(.semibold))
            .foregroundStyle(row.offline.isReady ? Brand.success : Color.secondary)
    }

    private func reload() async {
        loading = true
        let model = ProjectListModel(api: app.api, cache: app.cache, log: app.deps.log)
        rows = model.rows
        await model.refresh()
        rows = model.rows
        message = model.message
        loading = false
    }
}

/// Start a visit on site from a street address. It can be captured and sealed; upload waits until it is linked.
struct StartFromAddressSheet: View {
    let app: AppModel
    @State private var address = ""
    @State private var jobType: JobType = .remodel
    @State private var error: String?
    @State private var storageWarning: String?
    @Environment(\.dismiss) private var dismiss

    private func startNow() {
        do {
            try app.startVisit(origin: .address(address), jobType: jobType, projectAddress: nil)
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
                    Text("This visit is not linked to a Design Hub project yet. You can capture and finish it, but it "
                         + "can't be uploaded until you link it (Visits tab).").font(.caption)
                }
                if let error { Text(error).foregroundStyle(Brand.error) }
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
                    Button("Start") {
                        if let w = app.storageWarningBeforeVisit() { storageWarning = w } else { startNow() }
                    }
                }
            }
        }
    }
}
