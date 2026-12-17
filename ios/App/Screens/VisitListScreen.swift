import CaptureModels
import SwiftUI
import VisitFlow

/// C-08 Visits on this iPad with their upload status, plus: continue, link to a project, start a correction (C-09),
/// and "Free up space" (only when the server has every file, always confirmed).
struct VisitListScreen: View {
    @Bindable var app: AppModel
    @State private var rows: [VisitRow] = []
    @State private var hidden = 0
    @State private var error: String?
    @State private var linking: VisitRow?
    @State private var correcting: VisitRow?
    @State private var freeing: FreeSpaceFlow?
    /// v2: the visit whose waiting video the engineer wants to send over cellular (asks first).
    @State private var cellular: VisitRow?

    var body: some View {
        NavigationStack {
            List {
                if rows.isEmpty {
                    ContentUnavailableView("No visits on this iPad yet", systemImage: "list.bullet.rectangle",
                                           description: Text("Go to Projects, pick the job, and tap Start visit."))
                }
                ForEach(rows) { row in
                    VStack(alignment: .leading, spacing: 6) {
                        // UX-S18: the street address first; the project number is a detail.
                        HStack(alignment: .firstTextBaseline) {
                            Text(row.headline).font(.headline)
                            if row.replaces != nil {
                                Text("Correction").font(.callout.weight(.semibold))
                                    .padding(.horizontal, 6).padding(.vertical, 2)
                                    .background(Brand.tintPanel, in: RoundedRectangle(cornerRadius: 6))
                            }
                            Spacer()
                            Text(Self.day(row.startedAt)).font(.callout).foregroundStyle(.secondary)
                        }
                        Text(row.detailLine).font(.callout).foregroundStyle(.secondary)
                        UploadStatusLabel(advice: UploadAdvice.of(row.phase, online: app.network.isOnline,
                                                                  demoServer: app.isDemoServer),
                                          fraction: row.phase.fraction)
                        // v2: "Uploading 40% · video waits for Wi-Fi" (VisitRow.statusText adds the suffix).
                        if row.statusText != row.phase.text {
                            Text(row.statusText).font(.callout).foregroundStyle(.secondary)
                        }
                        // B7: side by side when they fit, stacked on a narrow iPhone instead of cut off.
                        ViewThatFits(in: .horizontal) {
                            HStack { rowActions(row) }
                            VStack(alignment: .leading) { rowActions(row) }
                        }
                        .font(.callout).controlSize(.large)
                    }
                    .padding(.vertical, 4)
                }
                if hidden > 0 { Text(VisitList.hiddenText(hidden)).font(.footnote).foregroundStyle(.secondary) }
                if let error { Text(error).foregroundStyle(Brand.error) }
            }
            .navigationTitle("Visits on this iPad")
            .refreshable { reload() }
            .onAppear(perform: reload)
            .onChange(of: app.visitsRevision) { reload() }
            .sheet(item: $linking) { row in LinkProjectSheet(app: app, visitID: row.visitID) { reload() } }
            .confirmationDialog("Start a correction?", isPresented: Binding(get: { correcting != nil },
                                                                            set: { if !$0 { correcting = nil } }),
                                titleVisibility: .visible, presenting: correcting) { row in
                Button("Start a correction") {
                    do { try app.startCorrection(of: row.visitID) } catch { self.error = VisitViewModel.message(error) }
                }
            } message: { _ in Text(Correction.explanation) }
            .confirmationDialog(FreeSpaceFlow.confirmTitle, isPresented: Binding(get: { freeing != nil },
                                                                                 set: { if !$0 { freeing = nil } }),
                                titleVisibility: .visible) {
                Button("Remove from this iPad", role: .destructive) {
                    if var f = freeing {
                        f.confirm(source: app.deps.uploads, log: app.deps.log)
                        if case .failed(let m) = f.state { error = m }
                    }
                    freeing = nil
                    reload()
                }
            } message: { Text(FreeSpaceFlow.confirmMessage) }
            .confirmationDialog(cellularTitle, isPresented: Binding(get: { cellular != nil },
                                                                    set: { if !$0 { cellular = nil } }),
                                titleVisibility: .visible, presenting: cellular) { row in
                Button(CellularVideo.sendNow) { allowCellular(row) }
                Button(CellularVideo.waitForWiFi, role: .cancel) { cellular = nil }
            }
        }
    }

    @ViewBuilder private func rowActions(_ row: VisitRow) -> some View {
        let advice = UploadAdvice.of(row.phase, online: app.network.isOnline, demoServer: app.isDemoServer)
        if !row.sealed {
            Button("Continue") { open(row) }.buttonStyle(.borderedProminent)
        } else {
            Button("View") { open(row) }.buttonStyle(.bordered)
        }
        if advice.offersUploadNow {
            Button("Upload now") { app.uploadNow() }.buttonStyle(.borderedProminent)
        }
        if row.projectNumber == nil {
            Button("Link to project") { linking = row }.buttonStyle(.bordered)
        }
        if row.canCorrect { Button("Start a correction") { correcting = row }.buttonStyle(.bordered) }
        if row.canUploadVideoOnCellular {
            Button(CellularVideo.buttonTitle) { cellular = row }.buttonStyle(.bordered)
        }
        if row.canFreeSpace {
            Button("Free up space") {
                var f = FreeSpaceFlow(row: row); f.ask(); freeing = f
            }.buttonStyle(.bordered)
        }
    }

    /// "Send 1.2 GB of video over cellular? This may use your data plan."
    private var cellularTitle: String { CellularVideo.confirmMessage(bytes: cellular?.waitingForWiFiBytes ?? 0) }

    private func allowCellular(_ row: VisitRow) {
        cellular = nil
        guard let allow = app.deps.allowCellularVideo else { return }
        Task { @MainActor in
            do { try await allow(row.visitID) } catch { self.error = VisitViewModel.message(error) }
            reload()
        }
    }

    /// "Dec 18, 2026" from the visit's start time.
    static func day(_ iso: String) -> String {
        Timestamps.date(iso).map { $0.formatted(date: .abbreviated, time: .omitted) } ?? String(iso.prefix(10))
    }

    private func reload() {
        // Only the signed-in engineer's visits (security review AS-7).
        let me = app.signedIn?.engineer.engineerID
        rows = VisitList.rows(listing: app.deps.listing, repository: app.deps.repository, source: app.deps.uploads,
                              engineerID: me)
        hidden = VisitList.hiddenCount(listing: app.deps.listing, repository: app.deps.repository, engineerID: me)
    }

    private func open(_ row: VisitRow) {
        do { try app.resumeVisit(id: row.visitID) } catch { self.error = VisitViewModel.message(error) }
    }
}

/// UX-S15: what the upload status means and why a visit waits, with an icon that VoiceOver reads.
struct UploadStatusLabel: View {
    let advice: UploadAdvice
    var fraction: Double? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(advice.title, systemImage: icon).foregroundStyle(color).font(.callout.weight(.semibold))
            if let fraction { ProgressView(value: fraction).tint(Brand.accent) }
            if let d = advice.detail { Text(d).font(.callout).foregroundStyle(.secondary) }
        }
        .accessibilityElement(children: .combine)
    }
    private var icon: String {
        switch advice.tone {
        case .neutral: return "internaldrive"
        case .progress: return "arrow.up.circle"
        case .good: return "checkmark.circle.fill"
        case .attention: return "exclamationmark.triangle.fill"
        }
    }
    private var color: Color {
        switch advice.tone {
        case .neutral: return .secondary
        case .progress: return Brand.accent
        case .good: return Brand.success
        case .attention: return Brand.warning
        }
    }
}

/// Link a visit started from an address to its Design Hub project (needed before upload; before sealing).
struct LinkProjectSheet: View {
    let app: AppModel
    let visitID: String
    let onDone: () -> Void
    @State private var number = ""
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("0000000000", text: $number).keyboardType(.numberPad).frame(minHeight: 44)
                } header: { Text("Design Hub project number (10 digits)") } footer: {
                    Text("Linking lets the finished visit upload to that project.")
                }
                if let error { Text(error).foregroundStyle(Brand.error) }
            }
            .navigationTitle("Link to project")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                // UX-S8: the number pad has no Return key on an iPhone.
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { endEditing() }.bold()
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Link") {
                        endEditing()
                        do {
                            try ProjectLink.link(try app.deps.repository.open(visitID: visitID), projectNumber: number,
                                                 log: app.deps.log)
                            onDone(); dismiss()
                        } catch { self.error = VisitViewModel.message(error) }
                    }
                }
            }
        }
    }
}
