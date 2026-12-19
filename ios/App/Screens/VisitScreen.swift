import CaptureCore
import CaptureModels
import SwiftUI
import VisitFlow

/// C-04 The visit: steps on the left (or a list on iPhone), the step on the right. Steps are a guide: any step can be
/// opened at any time. Every form, the camera and the scan open from here (Presenter.swift says why).
struct VisitScreen: View {
    @Bindable var vm: VisitViewModel

    var body: some View {
        let steps = vm.steps
        NavigationSplitView {
            List(selection: $vm.selectedStep) {
                Section {
                    VisitHeader(vm: vm, steps: steps)
                    // The one place the visit type is changed from; the sheet opens from this screen (Presenter.swift).
                    Button { vm.sheet = .mode } label: {
                        HStack {
                            Text(VisitModes.pickerTitle).foregroundStyle(Color.primary)
                            Spacer()
                            Text(vm.draft.mode.label).foregroundStyle(Color.secondary)
                            Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary)
                        }
                        .frame(minHeight: 44)
                    }
                    .disabled(vm.isSealed)
                    .accessibilityIdentifier("visit-mode-row")
                }
                Section {
                    ForEach(steps.filter { !$0.optionalForMode }) { p in
                        NavigationLink(value: p.step) { StepRow(progress: p, left: left(p), selected: vm.selectedStep == p.step) }
                    }
                }
                // Steps the visit type does not need: still one tap away, never counted.
                if steps.contains(where: { $0.optionalForMode }) {
                    Section(VisitMode.optionalHeader) {
                        ForEach(steps.filter { $0.optionalForMode }) { p in
                            NavigationLink(value: p.step) { StepRow(progress: p, left: left(p), selected: vm.selectedStep == p.step) }
                        }
                    }
                }
            }
            .navigationTitle("Visit")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { vm.app.closeVisit() } label: { Label("Visits", systemImage: "chevron.backward") }
                        .labelStyle(.titleAndIcon)
                        .accessibilityLabel("Close this visit and go back to the visit list. Everything is saved.")
                }
            }
        } detail: {
            NavigationStack {
                if let step = vm.selectedStep {
                    StepScreen(vm: vm, step: step)
                        .id(step)  // each step starts at its top
                        .toolbar {
                            ToolbarItem(placement: .primaryAction) {
                                Button { vm.sheet = .media } label: {
                                    Label("Photos and notes", systemImage: "photo.on.rectangle")
                                }
                            }
                        }
                } else {
                    ContentUnavailableView("Pick a step", systemImage: "list.bullet",
                                           description: Text("Start with Arrive, then use Next."))
                }
            }
        }
        .tint(Brand.accent)
        .cameraHost(vm)
        .sheet(item: $vm.sheet, onDismiss: { vm.refresh() }) { s in
            switch s {
            case .form(let t): FormRouter(vm: vm, target: t)
            case .skip(let title, let items): SkipSheet(vm: vm, title: title, items: items)
            case .skipQuestion(let key): SkipSheet(vm: vm, title: "Can't answer", items: [], question: key)
            case .walls: WallsSheet(vm: vm)
            case .media: MediaLibrarySheet(vm: vm)
            case .link: LinkProjectSheet(app: vm.app, visitID: vm.draft.visitID) { vm.refresh() }
            case .mode: VisitModeSheet(vm: vm)
            }
        }
        .fullScreenCover(item: $vm.scanning, onDismiss: { vm.refresh() }) { r in
            RoomScanScreen(writer: vm.writer, buildingID: vm.buildingID, floor: r.floor, engineerID: vm.engineerID,
                           onDone: { vm.scanning = nil })
        }
        .fullScreenCover(item: $vm.drawing, onDismiss: { vm.refresh() }) { r in
            PinDrawingScreen(vm: vm, request: r)
        }
        .fullScreenCover(isPresented: $vm.framingOpen, onDismiss: { vm.refresh() }) { FramingPlanScreen(vm: vm) }
        .alert(vm.errorTitle, isPresented: Binding(get: { vm.errorMessage != nil }, set: { if !$0 { vm.errorMessage = nil } })) {
            Button("OK") { vm.errorMessage = nil }
        } message: { Text(vm.errorMessage ?? "") }
        .onAppear { vm.refresh() }
        // UX-S4: GPS, date and time are recorded as soon as the visit opens (once).
        .task { await vm.recordArrival() }
    }

    /// What is left on a step; for Review, what is left in the whole visit.
    private func left(_ p: StepProgress) -> Int {
        p.step == .review ? 0 : StepTasks.openCount(p.step, in: vm.draft)
    }
}

/// A step in the list: its icon (a tick when done), its name, and how much is left.
struct StepRow: View {
    let progress: StepProgress
    let left: Int
    var selected = false
    @Environment(\.horizontalSizeClass) private var width
    var body: some View {
        let done = progress.state == .done
        HStack(spacing: 12) {
            TaskIcon(name: progress.step.icon, status: done ? .done : .todo, onAccent: selected && width == .regular)
            Text(progress.step.title).font(.body.weight(.medium))
            Spacer(minLength: 8)
            if !done, left > 0 { Text("\(left) left").font(.subheadline).foregroundStyle(.secondary) }
        }
        .frame(minHeight: 52)
        .accessibilityElement(children: .combine)
        .accessibilityValue(done ? "Done" : "")
    }
}

/// The visit at the top of the step list: the address first; the visit ID only small, for support.
struct VisitHeader: View {
    let vm: VisitViewModel
    let steps: [StepProgress]
    var body: some View {
        // Steps the visit type made optional are not counted.
        let counted = steps.filter { !$0.optionalForMode }
        let done = counted.filter { $0.state == .done }.count
        VStack(alignment: .leading, spacing: 8) {
            Text(vm.draft.project.address.isEmpty ? "Visit" : vm.draft.project.address).font(.title3.bold())
            Text([vm.draft.project.jobType.label,
                  vm.draft.project.projectNumber.map { "Project \($0)" } ?? "Not linked to a project yet"]
                .joined(separator: " · "))
                .font(.subheadline).foregroundStyle(.secondary)
            if vm.isSealed {
                Label("Finished and locked", systemImage: "lock.fill").font(.subheadline.weight(.semibold))
            } else {
                ProgressView(value: Double(done), total: Double(max(1, counted.count))) {
                    Text("\(done) of \(counted.count) steps done").font(.subheadline.weight(.medium))
                }
                .tint(Brand.success)
            }
            // C-02b: the drawings changed in Design Hub after this visit started.
            if !vm.isSealed, let pn = vm.draft.project.projectNumber, let u = vm.app.cache.entry(pn)?.lastUpdate,
               let changed = Timestamps.date(u.at), let started = Timestamps.date(vm.draft.startedAt), changed > started {
                Label("Drawings changed in Design Hub after this visit started (\(u.changes.summary)). Check them on "
                      + "the project before you finish.", systemImage: "arrow.triangle.2.circlepath.icloud")
                    .font(.callout).foregroundStyle(Brand.warning)
                    .accessibilityIdentifier("drawings-changed-warning")
            }
            if !vm.isSealed, let warning = StorageAdvice.banner(vm.storageLevel) {
                Label(warning, systemImage: "externaldrive.badge.exclamationmark")
                    .font(.callout).foregroundStyle(vm.storageLevel == .critical ? Brand.error : Brand.warning)
                    .accessibilityIdentifier("storage-warning")
            }
            if vm.draft.replaces != nil {
                let c = Correction.carriedCounts(vm.draft)
                Text("Correction of an earlier visit: \(c.carried) carried over, \(c.new) new").font(.callout)
            }
            if let extra = DisplayNames.extraItemsMissing(vm.draft.fable.status) {
                Text(extra).font(.subheadline).foregroundStyle(.secondary)
            }
            Text("Visit \(vm.draft.visitID)").font(.footnote).foregroundStyle(.tertiary)
                .accessibilityLabel("Visit reference for support: \(vm.draft.visitID)")
        }
        .padding(.vertical, 4)
    }
}
