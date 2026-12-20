import CaptureModels
import SwiftUI
import VisitFlow

/// One step of the visit: a short line on what it is about, then one card per thing to do. The bar at the bottom holds
/// the voice note and the way forward.
struct StepScreen: View {
    let vm: VisitViewModel
    let step: VisitStep
    @Environment(\.openCamera) private var openCamera
    @Environment(\.openURL) private var openURL

    var body: some View {
        let groups = StepTasks.groups(step, in: vm.draft)
        let open = groups.flatMap(\.tasks).filter { $0.required && $0.status.isOpen }.count
        let scans3D = step == .scans3D
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                // Review and Check drawings have no count of their own (a drawing is never "left to do").
                StepHeader(steps: vm.steps, step: step, badge: VisitSteps.headerBadge(step, in: vm.draft))
                if step == .review {
                    ReviewContent(vm: vm)
                } else if scans3D, !Scans3DSupport.isSupported {
                    Label(Scans3DStepModel.unsupportedText, systemImage: "info.circle").foregroundStyle(.secondary)
                        .padding(16).frame(maxWidth: .infinity, alignment: .leading).card()
                } else {
                    ForEach(groups) { g in
                        if let t = g.title {
                            Text(t).font(.headline).foregroundStyle(.secondary).padding(.top, 12).padding(.leading, 4)
                        }
                        ForEach(g.tasks) { t in card(t) }
                    }
                    if step == .drawings { DrawingsStepContent(vm: vm) }
                    if step == .questions, groups.isEmpty {
                        Text(QuestionText.noQuestions).foregroundStyle(.secondary).padding(16)
                            .frame(maxWidth: .infinity, alignment: .leading).card()
                    }
                    if step == .building, !vm.isSealed, !vm.draft.floorplan.buildings.isEmpty {
                        quiet("Add another building", "plus") { vm.sheet = .form(.building(nil)) }
                    }
                    if step == .measurements, !vm.isSealed {
                        Menu {
                            ForEach([MeasurementKind.span, .height, .opening, .other], id: \.self) { k in
                                Button(k.label) { vm.sheet = .form(.measurement(k, nil)) }
                            }
                        } label: { Label("Add another measurement", systemImage: "plus").frame(minHeight: 44) }
                            .padding(.leading, 4)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
        .background(Color(.systemGroupedBackground))
        .task(id: placeKey) { if step == .arrive { await vm.lookUpArrivalPlace() } }
        .navigationTitle(VisitSteps.positionTitle(of: step, in: vm.draft.mode, jobType: vm.draft.project.jobType))
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) { StepBar(vm: vm, step: step, ready: open == 0) }
    }

    private func quiet(_ title: String, _ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Label(title, systemImage: icon).frame(minHeight: 44) }.padding(.leading, 4)
    }

    // MARK: cards

    private func card(_ t: StepTask) -> some View {
        var t = t
        var busy = false
        if t.action == .gps {
            let s = vm.arrivalStatus
            busy = s == .locating
            switch s {
            case .locating: t.detail = "Finding your position…"
            case .recorded(let m): t.detail = [arrivalPlace, arrivalPosition.map { "\($0) (within \(m) m)" }, arrivalTime]
                .compactMap { $0 }.joined(separator: "\n")
            case .noGPS(let r): t.status = .skipped([r, arrivalTime].compactMap { $0 }.joined(separator: " · "))
            case .failed: t.status = .partly("No position yet. Step outside and try again.")
            case .waiting: break
            }
        }
        let items = t.itemIDs.compactMap { id in vm.draft.checklist.first { $0.id == id } }
        let missing = items.filter { ItemState.of($0, in: vm.draft) == .missing }
        // "Undo skip" is for items skipped by hand. One closed by a drawing pin reopens when its pin is changed.
        let closed = items.filter {
            if PinClosing.isPinClosed($0.id, in: vm.draft) { return false }
            if case .closedWithReason = ItemState.of($0, in: vm.draft) { return true } else { return false }
        }
        // An optional item next to a required one ("North angle") doesn't count as something to skip.
        let skippable = missing.contains(where: \.required) ? missing.filter(\.required) : missing
        if case .question(let key) = t.action {
            // A question is skipped by answering "can't answer" with the reason (the office gets it back).
            return TaskCard(vm: vm, task: t, onTap: { run(t) },
                            onSkip: t.status.isOpen ? { vm.sheet = .skipQuestion(key) } : nil, onReopen: nil)
                .accessibilityIdentifier("task-\(t.id)")
        }
        return TaskCard(vm: vm, task: t, busy: busy, choices: choices(t), extras: t.action == .gps ? gpsExtras : [],
                        onTap: { run(t) },
                        onSkip: skippable.isEmpty ? nil : { vm.sheet = .skip(title: t.title, items: skippable) },
                        onReopen: closed.isEmpty ? nil : {
                            vm.run { for i in closed { try ReviewModel.reopen(i.id, writer: vm.writer) } }.forEach { vm.show($0) }
                        })
            .accessibilityIdentifier("task-\(t.id)")
    }

    /// "17 Dec 2026 at 11:32 PM", in the device's own format. Visits from older builds: when the visit started.
    private var arrivalTime: String? {
        Timestamps.date(vm.draft.arrivalAt ?? vm.draft.startedAt)?.formatted(date: .abbreviated, time: .shortened)
    }

    /// "37.00000, -122.00000": what was recorded, always shown.
    private var arrivalPosition: String? {
        vm.draft.arrivalGPS.map { String(format: "%.5f, %.5f", $0.lat, $0.lon) }
    }

    /// "Near 12 Main Street, Springfield", above the coordinates; no line when the lookup finds no address.
    private var arrivalPlace: String? {
        guard vm.draft.arrivalGPS != nil else { return nil }
        switch vm.arrivalPlace {
        case .found(let address): return "Near \(address)"
        case .looking: return "Finding the address…"
        case .notFound: return nil
        case nil: return vm.isOnline ? "Finding the address…" : "The address shows when you're online."
        }
    }

    /// Look the address up again when the position or the connection changes.
    private var placeKey: String {
        "\(vm.draft.arrivalGPS.map { "\($0.lat),\($0.lon)" } ?? "") \(vm.isOnline)"
    }

    /// Check the position on a map, or record it again (both only once there is one).
    private var gpsExtras: [TaskChoice] {
        guard let g = vm.draft.arrivalGPS, vm.arrivalStatus != .locating else { return [] }
        return [
            TaskChoice(title: "Show on map") {
                let at = String(format: "%.6f,%.6f", g.lat, g.lon)
                if let url = URL(string: "maps://?ll=\(at)&q=Arrival") { openURL(url) }
            },
            TaskChoice(title: "Record again") { Task { await vm.recordArrival(force: true) } },
        ]
    }

    private func run(_ t: StepTask) {
        let d = vm.draft
        switch t.action {
        case .gps: Task { await vm.recordArrival(force: true) }
        case .photo(let item):
            openCamera(CameraRequest(checklistItemIDs: [item], onNewPhotos: { _ in vm.refresh() }))
        case .building(let id): open(.building(id.flatMap { i in d.floorplan.buildings.first { $0.id == i } }))
        case .floor(let f, let b): open(.floor(f, b, d.floorplan.floors.first { $0.id == f.rawValue }))
        case .scan: scan(floors.first ?? .first)
        case .walls, .bearingWalls: vm.sheet = .walls
        case .framingPlan: vm.framingOpen = true
        case .wallType: open(.wallType(nil))
        case .members(let types): if let m = types.first { open(.member(m, .first, nil)) }
        case .foundation: open(.foundation(nil))
        case .sheathing: open(.sheathing(nil))
        case .roofing: open(.roofing(nil))
        case .chimney: open(.chimney(nil))
        case .postSupport: open(.postSupport(nil))
        case .groundSlope: open(.groundSlope(nil))
        case .nearby: open(.nearby(nil))
        case .yard: open(.yard)
        case .utility(let k): open(.utility(k, d.site.utilities.first { $0.values.kind == k }))
        case .tapeCheck: open(.measurement(.tapeCheck, nil))
        case .question(let key): open(.question(key))
        case .meshScan(let kind): capture3D(.mesh(kind))
        case .video: capture3D(.video)
        case .markDone(let item):
            if let why = vm.run({ try ReviewModel.markDone(item, writer: vm.writer) }).first {
                vm.show(why, title: "Can't mark done yet")
            }
        case .openings, .hardware, .propertyLines: break  // these always ask which (choices below)
        }
    }

    private func open(_ t: EditTarget) { vm.sheet = .form(t) }

    private var floors: [FloorID] { vm.draft.floorplan.buildings.first?.values.floorIDs ?? [] }

    private func scan(_ f: FloorID) {
        if let why = vm.storageBlock(.scan) { vm.show(why, title: "Not enough space"); return }
        vm.scanning = .room(f)
    }

    private func capture3D(_ r: ScanRequest) {
        if let why = vm.storageBlock(.scan) { vm.show(why, title: "Not enough space"); return }
        vm.scanning = r
    }

    /// What the button asks when more than one kind can be added.
    private func choices(_ t: StepTask) -> [TaskChoice] {
        switch t.action {
        case .scan where floors.count > 1: return floors.map { f in TaskChoice(title: f.label) { scan(f) } }
        case .members(let types) where types.count > 1 || floors.count > 1:
            return types.flatMap { m in
                (floors.isEmpty ? [.first] : floors).map { f in
                    TaskChoice(title: floors.count > 1 ? "\(m.label), \(f.label.lowercased())" : m.label) { open(.member(m, f, nil)) }
                }
            }
        case .openings:
            return [OpeningKind.door, .window, .opening].map { k in TaskChoice(title: k.label) { open(.opening(k, nil, nil)) } }
        case .hardware: return HardwareKind.allCases.map { k in TaskChoice(title: k.label) { open(.hardware(k, nil)) } }
        case .propertyLines:
            return PropertyLineSide.allCases.map { s in TaskChoice(title: s.label) { open(.propertyLine(s, nil)) } }
        default: return []
        }
    }
}

/// Where you are and what the step is about, in two short lines.
struct StepHeader: View {
    let steps: [StepProgress]
    let step: VisitStep
    /// "Done", "Optional" or "3 left" (VisitSteps.headerBadge), or nil to leave it out.
    let badge: StepHeaderBadge?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            StepProgressBar(steps: steps.filter { !$0.optionalForMode }, current: step)
            HStack(alignment: .firstTextBaseline) {
                Text(step.title).font(.largeTitle.bold()).minimumScaleFactor(0.8).lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                switch badge {
                case .done?:
                    Label(StepHeaderBadge.done.text, systemImage: "checkmark.circle.fill").foregroundStyle(Brand.success)
                        .font(.subheadline.weight(.semibold))
                case let b?:
                    Text(b.text).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                        .accessibilityIdentifier(b == .optional ? "step-badge-optional" : "step-badge-left")
                case nil:
                    EmptyView()
                }
            }
            Text(step.summary).font(.body).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 4)
        .padding(.top, 8)
        .padding(.bottom, 8)
    }
}

/// Voice note on the left, the way forward on the right. While recording, the note takes the whole bar.
struct StepBar: View {
    let vm: VisitViewModel
    let step: VisitStep
    /// Nothing required is left on the step.
    let ready: Bool
    @State private var confirmFinish = false

    var body: some View {
        VoiceNote(vm: vm, trailing: AnyView(forward))
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
            .background(.bar)
            .overlay(alignment: .top) { Divider() }
            .confirmationDialog("Finish and lock this visit?", isPresented: $confirmFinish, titleVisibility: .visible) {
                Button("Finish & lock") {
                    vm.run { try ReviewModel.seal(vm.writer, gate: vm.deps.reviewGate, now: Date(), log: vm.deps.log) }
                        .forEach { vm.show($0, title: "Can't finish yet") }
                    vm.app.visitsRevision += 1
                }
                Button("Not yet", role: .cancel) {}
            } message: {
                Text("Nothing in this visit can change after this. It then uploads by itself when there is a connection.")
            }
    }

    @ViewBuilder private var forward: some View {
        if step == .review {
            if vm.isSealed {
                Button("Back to visits") { vm.app.closeVisit() }.buttonStyle(.brandPrimary)
            } else {
                Button("Finish & lock visit") { confirmFinish = true }
                    .buttonStyle(.brandPrimary)
                    .disabled(!vm.reviewOutcome.canSeal)
            }
        } else if let next = step.next(in: vm.draft.mode, jobType: vm.draft.project.jobType, v2Enabled: V2CaptureSetting.isEnabled) {
            if ready {
                Button { vm.selectedStep = next } label: { Text("Next: \(next.title)") }.buttonStyle(.brandPrimary)
            } else {
                // Work left here: going on is fine, but the cards come first.
                Button { vm.selectedStep = next } label: { Text("Next: \(next.title)") }.buttonStyle(.brandSecondary)
            }
        }
    }
}

// MARK: review

/// What is left, one row per step; then anything that belongs to no step.
struct ReviewContent: View {
    let vm: VisitViewModel

    var body: some View {
        let model = ReviewModel(draft: vm.draft, gate: vm.deps.reviewGate)
        if model.isSealed {
            FinishedSection(vm: vm) { vm.sheet = .link }
        } else {
            let left = model.leftByStep(in: vm.draft)
            let count = left.steps.reduce(0) { $0 + $1.left.count } + left.other.count
            summary(model, count)
            // Items the visit type does not need: one line, never listed.
            if let line = model.notNeededLine {
                Label(line, systemImage: "minus.circle").font(.subheadline).foregroundStyle(Color.secondary)
                    .padding(.horizontal, 4).accessibilityIdentifier("review-not-needed")
            }
            ForEach(left.steps) { r in row(r) }
            ForEach(left.other) { t in other(t) }
            ForEach(model.outcome.warnings, id: \.self) { w in
                Label(DisplayNames.clean(w, in: vm.draft), systemImage: "info.circle")
                    .font(.subheadline).foregroundStyle(.secondary).padding(.horizontal, 4)
            }
            if vm.draft.project.projectNumber == nil {
                Button("Link to a project") { vm.sheet = .link }.frame(minHeight: 44).padding(.leading, 4)
            }
            #if DEBUG
            // A8: test builds only. Not compiled into a Release build.
            if !AppDependencies.screenshotMode, count > 0 {
                Button("TEST: Close all remaining with a reason", role: .destructive) {
                    vm.run { try ReviewModel.debugCloseAllRemaining(writer: vm.writer) }.forEach { vm.show($0) }
                }
                .font(.subheadline).frame(minHeight: 44).padding(.leading, 4)
            }
            #endif
        }
    }

    private func summary(_ m: ReviewModel, _ left: Int) -> some View {
        let c = m.counts
        // The ring follows what this visit type needs: required items closed, out of required items.
        let needed = m.requiredProgress
        return HStack(spacing: 16) {
            ZStack {
                Circle().stroke(Color(.systemGray5), lineWidth: 8)
                Circle().trim(from: 0, to: Double(needed.closed) / Double(max(1, needed.total)))
                    .stroke(Brand.success, style: StrokeStyle(lineWidth: 8, lineCap: .round)).rotationEffect(.degrees(-90))
                if left == 0 { Image(systemName: "checkmark").font(.title2.bold()).foregroundStyle(Brand.success) }
                else { Text("\(left)").font(.title2.bold()) }
            }
            .frame(width: 64, height: 64)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(left == 0 ? "Ready to finish" : "\(left) thing\(left == 1 ? "" : "s") left").font(.title3.bold())
                // Items closed by a drawing pin are named apart: nobody skipped them.
                Text(DrawingPins.countsLine(done: c.done, closed: c.closed, in: vm.draft))
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .card()
        .accessibilityElement(children: .combine)
    }

    private func row(_ r: ReviewStepRow) -> some View {
        Button { vm.selectedStep = r.step } label: {
            HStack(spacing: 12) {
                TaskIcon(name: r.step.icon, status: .todo)
                VStack(alignment: .leading, spacing: 3) {
                    Text(r.step.title).font(.headline).foregroundStyle(.primary)
                    Text(r.left.joined(separator: ", ")).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                Text("\(r.left.count)").font(.subheadline.weight(.semibold)).foregroundStyle(Brand.accent)
                    .frame(minWidth: 28, minHeight: 28).background(Brand.accent.opacity(0.12), in: Capsule())
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .padding(14)
            .contentShape(Rectangle())
        }
        .buttonStyle(CardPressStyle())
        .card()
        .accessibilityLabel("\(r.step.title), \(r.left.count) left: \(r.left.joined(separator: ", "))")
    }

    /// Extra checklist items that belong to no step: done or skipped right here.
    @ViewBuilder private func other(_ t: ReviewModel.Todo) -> some View {
        if let id = t.itemID, let item = vm.draft.checklist.first(where: { $0.id == id }) {
            OtherItemCard(vm: vm, item: item)
        } else {
            Label(t.message, systemImage: "exclamationmark.circle.fill").foregroundStyle(Brand.warning)
                .padding(14).frame(maxWidth: .infinity, alignment: .leading).card()
        }
    }
}

struct OtherItemCard: View {
    let vm: VisitViewModel
    let item: ChecklistEntry
    @Environment(\.openCamera) private var openCamera

    var body: some View {
        let t = StepTasks.card(for: item, in: vm.draft)
        TaskCard(vm: vm, task: t, onTap: {
            if case .photo(let id) = t.action {
                openCamera(CameraRequest(checklistItemIDs: [id], onNewPhotos: { _ in vm.refresh() }))
            } else if let why = vm.run({ try ReviewModel.markDone(item.id, writer: vm.writer) }).first {
                vm.show(why, title: "Can't mark done yet")
            }
        }, onSkip: { vm.sheet = .skip(title: t.title, items: [item]) }, onReopen: nil)
    }
}
