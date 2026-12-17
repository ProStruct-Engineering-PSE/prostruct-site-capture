import CaptureCore
import CaptureModels
import SwiftUI
import VisitFlow

/// C-04 The visit: steps on the left (or a list on iPhone), the step on the right. A voice note button is under every
/// step. Steps are a guide: any step can be opened at any time; "Next: …" at the bottom of each step is the main way
/// forward (on an iPhone the step list is hidden behind Back).
struct VisitScreen: View {
    @Bindable var vm: VisitViewModel
    @State private var showingMedia = false

    var body: some View {
        let steps = vm.steps
        NavigationSplitView {
            List(selection: $vm.selectedStep) {
                Section {
                    VisitHeader(vm: vm)
                }
                Section {
                    ForEach(steps) { p in
                        NavigationLink(value: p.step) {
                            HStack(spacing: 12) {
                                Image(systemName: StepStyle.icon(p.state)).foregroundStyle(StepStyle.color(p.state))
                                    .font(.title3)
                                    .accessibilityLabel(StepStyle.text(p.state))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(p.step.title)
                                    if !p.missing.isEmpty && p.state != .done {
                                        Text("\(p.missing.count) to do").font(.callout).foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .frame(minHeight: 44)
                        }
                    }
                } header: {
                    Text(VisitSteps.headline(steps))
                }
            }
            .navigationTitle("Visit")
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
                    StepContainer(vm: vm, step: step)
                        .toolbar {
                            ToolbarItem(placement: .primaryAction) {
                                Button { showingMedia = true } label: {
                                    Label("Photos and notes", systemImage: "photo.on.rectangle")
                                }
                            }
                        }
                } else {
                    ContentUnavailableView("Pick a step", systemImage: "list.bullet",
                                           description: Text("Start with Arrive, then tap Next at the bottom of each step."))
                }
            }
        }
        .tint(Brand.accent)
        .sheet(isPresented: $showingMedia, onDismiss: { vm.refresh() }) { MediaLibrarySheet(vm: vm) }
        .alert(vm.errorTitle, isPresented: Binding(get: { vm.errorMessage != nil }, set: { if !$0 { vm.errorMessage = nil } })) {
            Button("OK") { vm.errorMessage = nil }
        } message: { Text(vm.errorMessage ?? "") }
        .onAppear { vm.refresh() }
        // UX-S4: GPS, date and time are recorded as soon as the visit opens (once).
        .task { await vm.recordArrival() }
    }
}

enum StepStyle {
    static func icon(_ s: StepState) -> String {
        switch s { case .done: return "checkmark.circle.fill"; case .inProgress: return "circle.lefthalf.filled"
        case .notStarted: return "circle" }
    }
    static func color(_ s: StepState) -> Color {
        switch s { case .done: return Brand.success; case .inProgress: return Brand.warning; case .notStarted: return .secondary }
    }
    static func text(_ s: StepState) -> String {
        switch s { case .done: return "Done"; case .inProgress: return "In progress"; case .notStarted: return "Not started" }
    }
}

/// The visit at the top of the step list: the address first; IDs only in a small details line for support.
struct VisitHeader: View {
    let vm: VisitViewModel
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(vm.draft.project.address.isEmpty ? "Visit" : vm.draft.project.address).font(.headline)
            Text([vm.draft.project.jobType.label,
                  vm.draft.project.projectNumber.map { "Project \($0)" } ?? "Not linked to a project yet"]
                .joined(separator: " · "))
                .font(.callout).foregroundStyle(.secondary)
            if vm.isSealed {
                Label("Finished and locked", systemImage: "lock.fill").font(.callout.weight(.semibold))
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
                Text(extra).font(.callout).foregroundStyle(Brand.warning)
            }
            Text("Visit \(vm.draft.visitID)").font(.footnote).foregroundStyle(.secondary)
                .accessibilityLabel("Visit reference for support: \(vm.draft.visitID)")
        }
        .padding(.vertical, 4)
    }
}

/// The frame around every step: where you are, what is still to do, the step itself, and Next.
struct StepContainer: View {
    let vm: VisitViewModel
    let step: VisitStep
    @State private var closing: ChecklistEntry?

    var body: some View {
        let steps = vm.steps
        let position = (VisitStep.allCases.firstIndex(of: step) ?? 0) + 1
        let todo = step == .review ? [] : StepItems.todo(step, in: vm.draft, review: nil)
        Form {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Step \(position) of \(VisitStep.allCases.count) · \(VisitSteps.headline(steps))")
                        .font(.callout.weight(.semibold)).foregroundStyle(Brand.teal)
                    ProgressView(value: Double(steps.filter { $0.state == .done }.count),
                                 total: Double(max(1, steps.count)))
                        .tint(Brand.accent)
                    Text(step.help).font(.callout)
                }
                .listRowBackground(Brand.tintPanel)
            }
            if !todo.isEmpty && !vm.isSealed {
                Section {
                    ForEach(todo) { t in
                        VStack(alignment: .leading, spacing: 6) {
                            Label(t.text, systemImage: "circle").font(.body)
                            if let id = t.itemID, let item = vm.draft.checklist.first(where: { $0.id == id }) {
                                Button("Can't do this? Give a reason") { closing = item }
                                    .buttonStyle(.bordered).font(.callout).frame(minHeight: 44)
                            }
                        }
                    }
                } header: { Text("Still to do (\(todo.count))") }
            }
            switch step {
            case .arrive: ArriveStepView(vm: vm)
            case .building: BuildingStepView(vm: vm)
            case .wallTypes: WallTypesStepView(vm: vm)
            case .rooms: RoomsStepView(vm: vm)
            case .structure: StructureStepView(vm: vm)
            case .site: SiteStepView(vm: vm)
            case .utilities: UtilitiesStepView(vm: vm)
            case .scans3D: Scans3DStepView(vm: vm)
            case .measurements: MeasurementsStepView(vm: vm)
            case .questions: QuestionsStepView(vm: vm)
            case .review: ReviewStepView(vm: vm)
            }
            OtherItemsSection(vm: vm, step: step)
            // UX-S9: the main way forward, on every step (on iPhone the step list is hidden).
            if let next = step.next {
                Section {
                    Button { vm.selectedStep = next } label: { Text("Next: \(next.title) →") }
                        .buttonStyle(.brandPrimary)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                } footer: {
                    Text("You can come back to any step later.")
                }
            }
        }
        .navigationTitle(step.title)
        .sheet(item: Binding(get: { closing.map(IdentifiedEntry.init) }, set: { closing = $0?.entry })) { e in
            CloseItemSheet(vm: vm, item: e.entry)
        }
        // The voice note sits under every step, full width (in the navigation bar its status line was cut off).
        .safeAreaInset(edge: .bottom) {
            VoiceNote(vm: vm)
                .frame(maxWidth: .infinity)
                .padding(.horizontal)
                .padding(.vertical, 8)
                .background(.thinMaterial)
        }
    }
}

/// UX-S13: checklist items of this step that no form on the step covers (damage photos, job-type extras, extra
/// checklist items), with "Mark done" and "Close with a reason". Items a form covers are not listed twice.
struct OtherItemsSection: View {
    let vm: VisitViewModel
    let step: VisitStep
    @State private var closing: ChecklistEntry?

    var body: some View {
        let items = StepItems.uncovered(step, in: vm.draft)
        if !items.isEmpty {
            Section("Also on the checklist for this step") {
                ForEach(items, id: \.id) { i in
                    ChecklistItemRow(vm: vm, item: i) { closing = i }
                }
            }
            .sheet(item: Binding(get: { closing.map(IdentifiedEntry.init) }, set: { closing = $0?.entry })) { e in
                CloseItemSheet(vm: vm, item: e.entry)
            }
        }
    }
}

struct IdentifiedEntry: Identifiable {
    let entry: ChecklistEntry
    var id: String { entry.id }
}

struct ChecklistItemRow: View {
    let vm: VisitViewModel
    let item: ChecklistEntry
    let onClose: () -> Void

    var body: some View {
        let state = ItemState.of(item, in: vm.draft)
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Group {
                    switch state {
                    case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(Brand.success)
                        .accessibilityLabel("Done")
                    case .closedWithReason: Image(systemName: "xmark.circle").foregroundStyle(Brand.warning)
                        .accessibilityLabel("Closed with a reason")
                    case .missing: Image(systemName: item.required ? "circle" : "circle.dotted").foregroundStyle(.secondary)
                        .accessibilityLabel("To do")
                    }
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                    Text(item.required ? (item.requiredIfPresent ? "Required if present" : "Required") : "Nice to have")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            if let note = ItemEvidence.progressNote(item.id, in: vm.draft) { Text(note).font(.callout).bold() }
            if let w = item.where { Text("Where: \(w)").font(.callout) }
            if let why = item.why { Text("Why: \(why)").font(.callout).foregroundStyle(.secondary) }
            if item.source != .standard {
                Text("From: \(DisplayNames.source(item.source))").font(.callout).foregroundStyle(.secondary)
            }
            if !item.alsoAskedBy.isEmpty {
                Text("Also asked for in: \(item.alsoAskedBy.map(DisplayNames.source).joined(separator: ", "))").font(.callout)
            }
            if case .closedWithReason(let r) = state { Text("Reason: \(r)").font(.callout).foregroundStyle(Brand.warning) }
            if !vm.isSealed {
                // Side by side when they fit (iPad), stacked on a narrow iPhone row instead of cut off.
                ViewThatFits(in: .horizontal) {
                    HStack { itemActions(state) }
                    VStack(alignment: .leading) { itemActions(state) }
                }
                .buttonStyle(.bordered).controlSize(.large).font(.callout)
            }
        }
    }
}

extension ChecklistItemRow {
    @ViewBuilder func itemActions(_ state: ItemState) -> some View {
        if state == .missing {
            Button("Mark done") {
                // UX-S13: say why it can't be marked done yet, not "Couldn't save".
                if let why = vm.run({ try ReviewModel.markDone(item.id, writer: vm.writer) }).first {
                    vm.show(why, title: "Can't mark done yet")
                }
            }
            Button("Close with a reason", action: onClose)
        } else {
            Button("Reopen") { vm.run { try ReviewModel.reopen(item.id, writer: vm.writer) }.forEach { vm.show($0) } }
        }
        if item.how == .photo {
            TakePhotoButton(vm: vm, checklistItemIDs: [item.id]) { _ in vm.refresh() }
        }
    }
}

/// "Can't capture this" with a reason ("no attic access", "not present").
struct CloseItemSheet: View {
    let vm: VisitViewModel
    let item: ChecklistEntry
    @State private var reason = ""
    @State private var problems: [FormProblem] = []

    var body: some View {
        let presets = ReviewModel.Row(item: item, state: .missing, captureCount: 0).reasonPresets
        FormSheet(vm: vm, title: "Close with a reason", problems: $problems, value: reason, saveTitle: "Close item",
                  onSave: {
                      problems = vm.runProblems { try ReviewModel.close(item.id, reason: reason, writer: vm.writer) }
                      return problems.isEmpty
                  }) {
            Section {
                TextField("Why can't this be captured?", text: $reason, axis: .vertical).frame(minHeight: 44)
                FieldProblem(field: "reason")
            } header: { Text(item.title) }
            Section("Pick a reason") {
                ForEach(presets, id: \.self) { p in
                    Button { reason = p } label: {
                        HStack {
                            Image(systemName: reason == p ? "checkmark.circle.fill" : "circle")
                            Text(p).foregroundStyle(.primary)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    }
                }
            }
        }
    }
}
