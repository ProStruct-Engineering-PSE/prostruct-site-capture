import CaptureCore
import CaptureModels
import SwiftUI
import VisitFlow

// Pieces shared by the step screens and the walls sheet.

/// A record row: its name, a second line, and a chevron so it reads as "tap to open".
struct RecordRow: View {
    let title: String
    var detail: String? = nil
    var attention = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(.primary)
                    if let detail {
                        Text(detail).font(.callout).foregroundStyle(attention ? Brand.warning : .secondary)
                    }
                }
                Spacer()
                Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
    }
}

/// Why a button is disabled, right under it (UX-S5 / C10).
struct DisabledReason: View {
    let text: String?
    var body: some View {
        if let text { Label(text, systemImage: "info.circle").font(.callout).foregroundStyle(.secondary) }
    }
}

/// UX-S6: set one type on every outside (or inside) wall at once; open the walls that differ afterwards.
struct WallBulkMenu: View {
    let vm: VisitViewModel
    @State private var choice: BulkChoice?
    @State private var message: String?

    struct BulkChoice: Identifiable {
        let typeID: String
        let side: WallSide
        var id: String { typeID + side.rawValue }
    }

    var body: some View {
        let types = vm.draft.floorplan.wallTypes
        let walls = vm.draft.floorplan.walls
        VStack(alignment: .leading, spacing: 6) {
            Menu {
                ForEach(types, id: \.id) { t in
                    Section(DisplayNames.wallType(t)) {
                        Button("All outside walls") { choice = BulkChoice(typeID: t.id, side: .exterior) }
                        Button("All inside walls") { choice = BulkChoice(typeID: t.id, side: .interior) }
                    }
                }
            } label: {
                Label("Set a type for all outside or all inside walls", systemImage: "square.stack.3d.up")
                    .frame(minHeight: 44)
            }
            .disabled(vm.isSealed || types.isEmpty || walls.isEmpty)
            DisabledReason(text: walls.isEmpty ? "Scan a room first: walls come from the scan."
                           : types.isEmpty ? "Add a wall type first (Wall types step)." : nil)
            if let message { Text(message).font(.callout).foregroundStyle(Brand.success) }
        }
        .confirmationDialog("Set the wall type", isPresented: Binding(get: { choice != nil }, set: { if !$0 { choice = nil } }),
                            titleVisibility: .visible, presenting: choice) { c in
            let plan = WallBulk.plan(typeID: c.typeID, side: c.side, in: vm.draft)
            if let t = WallBulk.title(typeID: c.typeID, side: c.side, in: vm.draft, includeAssigned: false) {
                Button(t) { apply(c, includeAssigned: false) }
            }
            if !plan.assignedOtherwise.isEmpty {
                Button("Also change the \(plan.assignedOtherwise.count) that already have another type") {
                    apply(c, includeAssigned: true)
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { c in
            let plan = WallBulk.plan(typeID: c.typeID, side: c.side, in: vm.draft)
            Text(plan.unassigned.isEmpty && plan.assignedOtherwise.isEmpty
                 ? "Every \(c.side == .exterior ? "outside" : "inside") wall already has this type."
                 : "Then open any wall that is different and change it.")
        }
    }

    private func apply(_ c: BulkChoice, includeAssigned: Bool) {
        var n = 0
        let problems = vm.run {
            n = try WallBulk.apply(typeID: c.typeID, side: c.side, includeAssigned: includeAssigned, writer: vm.writer,
                                   stamp: Stamp(by: vm.engineerID, date: Date()))
        }
        if let p = problems.first { vm.show(p) } else {
            message = "\(DisplayNames.wallType(c.typeID, in: vm.draft)) set on \(n) wall\(n == 1 ? "" : "s"). "
                + "Open any wall that is different to change it."
        }
    }
}

/// UX-S16: after finishing: "Locked – uploading…", Upload now, and Back to visits.
struct FinishedSection: View {
    let vm: VisitViewModel
    let onLink: () -> Void

    var body: some View {
        let _ = vm.app.visitsRevision
        let phase = VisitList.phase(vm.draft, source: vm.deps.uploads)
        let advice = UploadAdvice.of(phase, online: vm.isOnline, demoServer: vm.app.isDemoServer)
        Section {
            VStack(alignment: .leading, spacing: 8) {
                Label(headline(phase, advice), systemImage: "lock.fill").font(.headline)
                if let f = phase.fraction { ProgressView(value: f).tint(Brand.accent) }
                if let d = advice.detail { Text(d).font(.callout) }
                Text("Nothing in this visit can change now. To fix something, start a correction from the Visits list.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
            if advice.offersUploadNow {
                Button("Upload now") { vm.app.uploadNow() }.buttonStyle(.bordered).frame(minHeight: 44)
            }
            if advice.offersLink || vm.draft.project.projectNumber == nil {
                Button("Link to project") { onLink() }.buttonStyle(.bordered).frame(minHeight: 44)
            }
            Button("Back to visits") { vm.app.closeVisit() }
                .buttonStyle(.brandPrimary)
                .padding(.vertical, 4)
        } header: { Text("Finished") }
    }

    private func headline(_ phase: UploadDisplayPhase, _ advice: UploadAdvice) -> String {
        switch phase {
        case .uploading(let p): return "Locked – uploading \(p)%"
        case .savedOnDevice where vm.isOnline && !vm.app.isDemoServer: return "Locked – uploading…"
        default: return "Locked – \(advice.title.prefix(1).lowercased() + advice.title.dropFirst())"
        }
    }
}
