import CaptureModels
import SwiftUI
import VisitFlow

/// C-04 The visit: steps on the left (or a list on iPhone), the step on the right. A voice note button is always in
/// the toolbar. Steps are a guide: any step can be opened at any time.
struct VisitScreen: View {
    @Bindable var vm: VisitViewModel

    var body: some View {
        NavigationSplitView {
            List(selection: $vm.selectedStep) {
                Section {
                    VisitHeader(vm: vm)
                }
                Section("Steps") {
                    ForEach(vm.steps) { p in
                        NavigationLink(value: p.step) {
                            HStack {
                                Image(systemName: icon(p.state)).foregroundStyle(color(p.state))
                                VStack(alignment: .leading) {
                                    Text(p.step.title)
                                    if !p.missing.isEmpty {
                                        Text("\(p.missing.count) to do").font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Visit")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { vm.app.closeVisit() } }
            }
        } detail: {
            NavigationStack {
                if let step = vm.selectedStep {
                    StepContainer(vm: vm, step: step)
                } else {
                    Text("Pick a step").foregroundStyle(.secondary)
                }
            }
        }
        .alert("Couldn't save", isPresented: Binding(get: { vm.errorMessage != nil }, set: { if !$0 { vm.errorMessage = nil } })) {
            Button("OK") { vm.errorMessage = nil }
        } message: { Text(vm.errorMessage ?? "") }
        .onAppear { vm.refresh() }
    }

    private func icon(_ s: StepState) -> String {
        switch s { case .done: return "checkmark.circle.fill"; case .inProgress: return "circle.lefthalf.filled"
        case .notStarted: return "circle" }
    }
    private func color(_ s: StepState) -> Color {
        switch s { case .done: return .green; case .inProgress: return .orange; case .notStarted: return .secondary }
    }
}

struct VisitHeader: View {
    let vm: VisitViewModel
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(vm.draft.project.projectNumber.map { "Project \($0)" } ?? "No project yet").font(.headline)
            Text(vm.draft.project.address).font(.callout)
            Text("\(vm.draft.project.jobType.label) · \(vm.draft.visitID)").font(.caption).foregroundStyle(.secondary)
            if vm.isSealed { Label("Sealed: read-only", systemImage: "lock.fill").font(.caption) }
            if let old = vm.draft.replaces {
                let c = Correction.carriedCounts(vm.draft)
                Text("Correction of \(old): \(c.carried) carried, \(c.new) new").font(.caption)
            }
            if vm.draft.fable.status != .ok {
                Text(ErrorCode.fableFailed.userMessage).font(.caption).foregroundStyle(.orange)
            }
        }
    }
}

/// The frame around every step: explanation, what is missing, the step itself, and a voice note button.
struct StepContainer: View {
    let vm: VisitViewModel
    let step: VisitStep

    var body: some View {
        let p = VisitSteps.progress(of: step, in: vm.draft, review: step == .review ? vm.reviewOutcome : nil)
        Form {
            Section {
                Text(step.help).font(.callout)
                if !p.missing.isEmpty && step != .review {
                    DisclosureGroup("Still to do (\(p.missing.count))") {
                        ForEach(p.missing, id: \.self) { Text($0).font(.callout) }
                    }
                }
            }
            switch step {
            case .arrive: ArriveStepView(vm: vm)
            case .building: BuildingStepView(vm: vm)
            case .wallTypes: WallTypesStepView(vm: vm)
            case .rooms: RoomsStepView(vm: vm)
            case .structure: StructureStepView(vm: vm)
            case .site: SiteStepView(vm: vm)
            case .utilities: UtilitiesStepView(vm: vm)
            case .measurements: MeasurementsStepView(vm: vm)
            case .questions: QuestionsStepView(vm: vm)
            case .review: ReviewStepView(vm: vm)
            }
            OtherItemsSection(vm: vm, step: step)
        }
        .navigationTitle(step.title)
        .toolbar {
            ToolbarItem(placement: .primaryAction) { VoiceNote(vm: vm) }
        }
    }
}

/// Checklist items of this step that no form covers (e.g. Fable's), with "done" and "close with a reason".
struct OtherItemsSection: View {
    let vm: VisitViewModel
    let step: VisitStep
    @State private var closing: ChecklistEntry?

    var body: some View {
        let items = vm.draft.checklist.filter { VisitStep.step(for: $0) == step && $0.source != .planGen }
        if !items.isEmpty && step != .review {
            Section("Checklist for this step") {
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
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                switch state {
                case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                case .closedWithReason: Image(systemName: "xmark.circle").foregroundStyle(.orange)
                case .missing: Image(systemName: item.required ? "circle" : "circle.dotted").foregroundStyle(.secondary)
                }
                Text(item.title)
                Spacer()
                Text(item.required ? (item.requiredIfPresent ? "Required if present" : "Required") : "Nice to have")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let note = ItemEvidence.progressNote(item.id, in: vm.draft) { Text(note).font(.caption).bold() }
            if let w = item.where { Text("Where: \(w)").font(.caption) }
            if let why = item.why { Text("Why: \(why)").font(.caption).foregroundStyle(.secondary) }
            if !item.alsoAskedBy.isEmpty { Text("Also asked by \(item.alsoAskedBy.map(\.rawValue).joined(separator: ", "))").font(.caption) }
            if case .closedWithReason(let r) = state { Text("Reason: \(r)").font(.caption).foregroundStyle(.orange) }
            if !vm.isSealed {
                HStack {
                    if state == .missing {
                        Button("Mark done") { vm.run { try ReviewModel.markDone(item.id, writer: vm.writer) } .forEach { vm.errorMessage = $0 } }
                        Button("Close with a reason", action: onClose)
                    } else {
                        Button("Reopen") { vm.run { try ReviewModel.reopen(item.id, writer: vm.writer) } .forEach { vm.errorMessage = $0 } }
                    }
                    if item.how == .photo {
                        TakePhotoButton(vm: vm, checklistItemIDs: [item.id]) { _ in vm.refresh() }
                    }
                }
                .buttonStyle(.bordered).font(.caption)
            }
        }
    }
}

/// "Can't capture this" with a reason ("no attic access", "not present").
struct CloseItemSheet: View {
    let vm: VisitViewModel
    let item: ChecklistEntry
    @State private var reason = ""
    @State private var problems: [String] = []

    var body: some View {
        let presets = ReviewModel.Row(item: item, state: .missing, captureCount: 0).reasonPresets
        FormSheet(title: "Close with a reason", readOnly: vm.isSealed, problems: $problems, onSave: {
            problems = vm.run { try ReviewModel.close(item.id, reason: reason, writer: vm.writer) }
            return problems.isEmpty
        }) {
            Section(item.title) {
                TextField("Why can't this be captured?", text: $reason, axis: .vertical)
                ForEach(presets, id: \.self) { p in Button(p) { reason = p } }
            }
        }
    }
}
