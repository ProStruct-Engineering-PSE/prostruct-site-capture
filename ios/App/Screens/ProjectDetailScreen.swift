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
    /// The visit type the engineer tapped, or nil to follow the suggestion for the job type.
    @State private var mode: VisitMode?
    @State private var status: OfflineStatus = .notDownloaded
    @State private var entry: CachedProject?
    @State private var error: String?
    @State private var downloading = false
    @State private var storageWarning: String?

    var body: some View {
        Form {
            Section {
                Text(entry?.address ?? summary?.address ?? "Address not known").font(.headline)
                Text(entry?.scopeSummary ?? summary?.scopeSummary ?? "").font(.callout).foregroundStyle(.secondary)
                Text("Project \(projectNumber)").font(.callout).foregroundStyle(.secondary)
            }
            if let note = summary?.supportNote
                ?? ProjectTypeAdvice.note(hubProjectType: entry?.hubProjectType, support: entry?.siteCaptureSupport) {
                Section {
                    Label(note, systemImage: "exclamationmark.triangle.fill")
                        .font(.callout).foregroundStyle(Brand.warning)
                        .accessibilityIdentifier("project-type-note")
                }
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
            if let jt = jobType {
                Section {
                    VisitModeRows(jobType: jt, selected: mode ?? VisitMode.suggested(for: jt)) { picked in mode = picked }
                } header: { Text(VisitModes.pickerTitle) } footer: { Text(VisitModes.pickerFooter) }
            }
            // C-02b: newer drawings in Design Hub, not on this device yet (mobile data, or auto-download off).
            if case .updateAvailable(let what) = shown {
                Section {
                    Label("Newer drawings in Design Hub: \(what).", systemImage: "arrow.triangle.2.circlepath.icloud")
                        .font(.callout.weight(.semibold)).foregroundStyle(Brand.warning)
                    Button(downloading ? "Updating…" : "Update drawings now") { Task { await download() } }
                        .buttonStyle(.brandPrimary).disabled(downloading || busy || jobType == nil)
                } footer: { Text("Only the new and changed drawings are downloaded.") }
            }
            // The last update that brought new or changed drawings, shown until the engineer has seen it once.
            if let u = entry?.lastUpdate, !u.seen {
                Section {
                    Label("Drawings updated \(Self.when(u.at)): \(u.changes.summary).", systemImage: "sparkles")
                        .font(.callout.weight(.semibold)).foregroundStyle(Brand.success)
                    ForEach(u.changes.added + u.changes.changed, id: \.self) { Text($0).font(.callout) }
                }
            }
            Section("On this device") {
                Label(shown.label, systemImage: OfflineLook.icon(shown))
                if case .downloading(let p) = shown { ProgressView(value: Double(p), total: 100) }
                if shown.isReady {
                    Button("Download again") { Task { await download() } }.disabled(downloading || busy).frame(minHeight: 44)
                }
                if let e = entry {
                    switch e.questions {
                    case .none: Text("The office has no questions for this project yet. The standard checklist is ready.")
                        .font(.callout)
                    case .loaded(let n): Text("\(n) question\(n == 1 ? "" : "s") from the office downloaded.").font(.callout)
                    case .unreadable: Text("The office's questions are in a format this app doesn't know: they show as "
                                           + "plain text.").font(.callout).foregroundStyle(Brand.warning)
                    }
                    if let extra = DisplayNames.extraItemsMissing(e.fableStatus) {
                        Text(extra).font(.callout).foregroundStyle(.secondary)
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
        }
        // One clear next action, always in view: download first, then start.
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 8) {
                if let error { Text(error).font(.subheadline).foregroundStyle(Brand.error) }
                if status.isReady {
                    Button("Start visit") { start() }.buttonStyle(.brandPrimary).disabled(jobType == nil)
                } else {
                    Button(downloading || busy ? "Downloading…" : "Download for offline use") { Task { await download() } }
                        .buttonStyle(.brandPrimary).disabled(downloading || busy || jobType == nil)
                    Button("Start without downloading") { start() }
                        .font(.subheadline.weight(.medium)).frame(minHeight: 40).disabled(jobType == nil)
                }
                if jobType == nil { Text("Pick the job type first.").font(.subheadline).foregroundStyle(.secondary) }
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            .frame(maxWidth: 720).frame(maxWidth: .infinity)
            .background(.bar)
        }
        .navigationTitle(summary?.address ?? "Project")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Low storage", isPresented: Binding(get: { storageWarning != nil }, set: { if !$0 { storageWarning = nil } })) {
            Button("Start anyway") { storageWarning = nil; startNow() }
            Button("Cancel", role: .cancel) { storageWarning = nil }
        } message: {
            Text(storageWarning ?? "")
        }
        .onAppear(perform: load)
        .onChange(of: app.syncRevision) { load() }
        .onDisappear { app.cache.markUpdateSeen(projectNumber) }
    }

    /// The background download's status while it runs, else this screen's own.
    private var shown: OfflineStatus { app.syncStatus[projectNumber] ?? status }
    private var busy: Bool { app.isSyncing(projectNumber) }

    static func when(_ iso: String) -> String {
        guard let d = Timestamps.date(iso) else { return "" }
        return d.formatted(.dateTime.day().month(.abbreviated))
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
                               projectAddress: summary?.address, mode: mode ?? VisitMode.suggested(for: jt))
        } catch { self.error = VisitViewModel.message(error) }
    }
}
