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
                    Text("No visits yet. Start one from a project.").foregroundStyle(.secondary)
                }
                ForEach(rows) { row in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(row.title).font(.headline)
                            if row.replaces != nil { Text("Correction").font(.caption).padding(3).background(Color.yellow.opacity(0.4)) }
                            Spacer()
                            Text(row.startedAt.prefix(10)).font(.caption).foregroundStyle(.secondary)
                        }
                        Text(row.address).font(.callout)
                        Text("\(row.jobType.label) · \(row.visitID)").font(.caption).foregroundStyle(.secondary)
                        UploadStatusLabel(phase: row.phase)
                        // v2: shown here unless the status text already says it (VisitFlow appends it).
                        if row.waitingForWiFiBytes > 0 && !row.phase.text.contains("video waits for Wi-Fi") {
                            Text("Video waits for Wi-Fi").font(.caption).foregroundStyle(.secondary)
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
                if let error { Text(error).foregroundStyle(.red) }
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
                Button("Send now") { allowCellular(row) }
                Button("Wait for Wi-Fi", role: .cancel) { cellular = nil }
            }
        }
    }

    @ViewBuilder private func rowActions(_ row: VisitRow) -> some View {
        if !row.sealed {
            Button("Continue") { open(row) }.buttonStyle(.borderedProminent)
        } else {
            Button("View") { open(row) }.buttonStyle(.bordered)
        }
        if row.projectNumber == nil && !row.sealed {
            Button("Link to project") { linking = row }.buttonStyle(.bordered)
        }
        if row.canCorrect { Button("Start a correction") { correcting = row }.buttonStyle(.bordered) }
        if row.canUploadVideoOnCellular && row.waitingForWiFiBytes > 0 {
            Button("Upload video on cellular") { cellular = row }.buttonStyle(.bordered)
        }
        if row.canFreeSpace {
            Button("Free up space") {
                var f = FreeSpaceFlow(row: row); f.ask(); freeing = f
            }.buttonStyle(.bordered)
        }
    }

    /// "Send 1.2 GB of video over cellular? This may use your data plan."
    private var cellularTitle: String {
        let bytes = cellular?.waitingForWiFiBytes ?? 0
        let size = bytes >= 100_000_000 ? String(format: "%.1f GB", Double(bytes) / 1_000_000_000)
            : "\(max(1, bytes / 1_000_000)) MB"
        return "Send \(size) of video over cellular? This may use your data plan."
    }

    private func allowCellular(_ row: VisitRow) {
        cellular = nil
        guard let allow = app.deps.allowCellularVideo else { return }
        Task { @MainActor in
            do { try await allow(row.visitID) } catch { self.error = VisitViewModel.message(error) }
            reload()
        }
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

struct UploadStatusLabel: View {
    let phase: UploadDisplayPhase
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(phase.text, systemImage: icon).foregroundStyle(color).font(.callout.weight(.semibold))
            if let f = phase.fraction { ProgressView(value: f) }
        }
    }
    private var icon: String {
        switch phase.tone {
        case .neutral: return "internaldrive"
        case .progress: return "arrow.up.circle"
        case .good: return "checkmark.circle.fill"
        case .attention: return "exclamationmark.triangle.fill"
        }
    }
    private var color: Color {
        switch phase.tone {
        case .neutral: return .secondary
        case .progress: return .blue
        case .good: return .green
        case .attention: return .orange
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
                Section("Design Hub project number (10 digits)") {
                    TextField("0000000000", text: $number).keyboardType(.numberPad)
                }
                if let error { Text(error).foregroundStyle(.red) }
            }
            .navigationTitle("Link to project")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Link") {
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
