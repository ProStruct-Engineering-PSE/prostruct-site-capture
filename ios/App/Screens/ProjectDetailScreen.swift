import CaptureCore
import CaptureModels
import SwiftUI
import VisitFlow

/// One project: confirm the job type, download for offline use, open drawings, start a visit.
struct ProjectDetailScreen: View {
    let app: AppModel
    let projectNumber: String
    let summary: ProjectRow?
    let onChange: () async -> Void
    @State private var jobType: JobType?
    @State private var status: OfflineStatus = .notDownloaded
    @State private var entry: CachedProject?
    @State private var error: String?
    @State private var downloading = false
    @State private var storageWarning: String?

    var body: some View {
        Form {
            Section("Project \(projectNumber)") {
                Text(entry?.address ?? summary?.address ?? "")
                Text(entry?.scopeSummary ?? summary?.scopeSummary ?? "").font(.callout).foregroundStyle(.secondary)
            }
            Section {
                Picker("Job type", selection: $jobType) {
                    Text("Pick the job type").tag(JobType?.none)
                    ForEach(JobType.allCases, id: \.self) { Text($0.label).tag(Optional($0)) }
                }
            } header: { Text("Job type") } footer: {
                Text(summary?.jobType == nil ? "Design Hub doesn't say. Pick what the job is."
                     : "From Design Hub. Change it if the job on site is different.")
            }
            Section("On this iPad") {
                Label(status.label, systemImage: status.isReady ? "checkmark.icloud" : "icloud.and.arrow.down")
                if case .downloading(let p) = status { ProgressView(value: Double(p), total: 100) }
                Button(status.isReady ? "Download again" : "Download for offline use") { Task { await download() } }
                    .disabled(downloading || jobType == nil)
                if let e = entry {
                    switch e.questions {
                    case .none: Text(ErrorCode.checklistQuestionsUnavailable.userMessage).font(.caption)
                    case .loaded(let n): Text("\(n) plan gen question\(n == 1 ? "" : "s") downloaded.").font(.caption)
                    case .unreadable(let code): Text(code.userMessage).font(.caption).foregroundStyle(Brand.warning)
                    }
                    if e.fableStatus != .ok {
                        Text(ErrorCode.fableFailed.userMessage).font(.caption).foregroundStyle(Brand.warning)
                    }
                }
            }
            if let e = entry, !e.files.isEmpty {
                Section("Drawings and files") {
                    ForEach(e.files) { f in
                        if let url = app.cache.fileURL(projectNumber, f) {
                            NavigationLink { DrawingViewer(title: f.label, url: url, isPDF: f.isPDF) } label: {
                                Label(f.label, systemImage: f.isPDF ? "doc.richtext" : "doc")
                            }
                        } else {
                            Label("\(f.label): \(ErrorCode.hubFileUnavailable.userMessage)", systemImage: "exclamationmark.triangle")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            Section {
                Button("Start visit") { start() }.buttonStyle(.borderedProminent).disabled(jobType == nil)
            } footer: {
                Text(status.isReady ? "Everything for this visit is on the iPad. No signal needed."
                     : "Not downloaded: the visit will use the standard checklist only.")
            }
            if let error { Section { Text(error).foregroundStyle(Brand.error) } }
        }
        .navigationTitle("Project")
        .alert("Low storage", isPresented: Binding(get: { storageWarning != nil }, set: { if !$0 { storageWarning = nil } })) {
            Button("Start anyway") { storageWarning = nil; startNow() }
            Button("Cancel", role: .cancel) { storageWarning = nil }
        } message: {
            Text(storageWarning ?? "")
        }
        .onAppear(perform: load)
    }

    private func load() {
        entry = app.cache.entry(projectNumber)
        status = app.cache.status(projectNumber)
        if jobType == nil { jobType = app.starter.suggestedJobType(for: projectNumber) ?? summary?.jobType }
    }

    private func download() async {
        guard let jt = jobType else { return }
        downloading = true; error = nil
        defer { downloading = false }
        do {
            try await app.downloader().download(projectNumber: projectNumber, jobType: jt) { p in
                status = .downloading(percent: p.percent)
            }
        } catch {
            self.error = VisitViewModel.message(error)
        }
        load()
        await onChange()
    }

    private func start() {
        if let w = app.storageWarningBeforeVisit() { storageWarning = w; return }
        startNow()
    }

    private func startNow() {
        guard let jt = jobType else { return }
        do {
            try app.startVisit(origin: .project(projectNumber: projectNumber), jobType: jt,
                               projectAddress: summary?.address)
        } catch { self.error = VisitViewModel.message(error) }
    }
}
