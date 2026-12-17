import CaptureModels
import SwiftUI
import VisitFlow

// The content of each visit step (inside StepContainer's Form). Forms open as sheets through FormRouter.

/// Arrive: GPS, date and time automatically; street-front and address-number photos. NEEDS DEVICE TEST (GPS, camera).
struct ArriveStepView: View {
    let vm: VisitViewModel
    @State private var locating = false
    @State private var askReason = false
    @State private var reason = Arrive.noFixReason

    var body: some View {
        Section("GPS, date and time") {
            if let g = vm.draft.arrivalGPS {
                Label("Recorded (accuracy about \(Int(g.accuracyM)) m)", systemImage: "location.fill")
                if let hint = Arrive.accuracyHint(g) { Text(hint).font(.caption).foregroundStyle(Brand.warning) }
            } else if let r = vm.draft.arrivalGPSNullReason {
                Label("No GPS: \(r)", systemImage: "location.slash")
            }
            Button(locating ? "Getting GPS..." : "Record arrival now") { Task { await locate() } }
                .disabled(locating || vm.isSealed)
            if askReason {
                TextField("Why is there no GPS?", text: $reason)
                Button("Save without GPS") {
                    vm.run { try Arrive.record(vm.writer, fix: nil, reason: reason, now: Date()) }
                        .forEach { vm.errorMessage = $0 }
                    askReason = false
                }
            }
        }
        Section("Photos") {
            PhotoItemRow(vm: vm, title: "Street-front photo", itemID: Arrive.streetFrontItem)
            PhotoItemRow(vm: vm, title: "Address number photo", itemID: Arrive.addressNumberItem)
        }
    }

    private func locate() async {
        locating = true
        let fix = await vm.deps.location.currentFix()
        locating = false
        if let fix {
            vm.run { try Arrive.record(vm.writer, fix: fix, now: Date()) }.forEach { vm.errorMessage = $0 }
        } else {
            askReason = true
        }
    }
}

/// A checklist item answered by a photo: status, and a button to take it.
struct PhotoItemRow: View {
    let vm: VisitViewModel
    let title: String
    let itemID: String
    var body: some View {
        let ids = vm.draft.photos.filter { $0.checklistItemIDs.contains(itemID) }.map(\.id)
        HStack {
            Image(systemName: ids.isEmpty ? "circle" : "checkmark.circle.fill").foregroundStyle(ids.isEmpty ? Color.secondary : Brand.success)
            VStack(alignment: .leading) {
                Text(title)
                if !ids.isEmpty { Text(ids.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer()
            TakePhotoButton(vm: vm, title: ids.isEmpty ? "Take photo" : "Another", checklistItemIDs: [itemID]) { _ in vm.refresh() }
        }
    }
}

struct BuildingStepView: View {
    let vm: VisitViewModel
    @State private var editing: EditTarget?

    var body: some View {
        Section("Buildings") {
            ForEach(vm.draft.floorplan.buildings, id: \.id) { b in
                Button { editing = .building(b) } label: {
                    VStack(alignment: .leading) {
                        Text("\(b.id) \(b.values.name)").font(.headline)
                        Text("Origin: \(b.values.origin)").font(.caption)
                        Text("x: \(b.values.xAxis) · y: \(b.values.yAxis)").font(.caption)
                        Text(b.values.northAngleDeg.map { "North: \(Int($0))°" } ?? "North: not checked").font(.caption)
                    }
                }
                ForEach(b.values.floorIDs, id: \.self) { f in
                    let rec = vm.draft.floorplan.floors.first { $0.id == f.rawValue }
                    Button { editing = .floor(f, b.id, rec) } label: {
                        Label("\(f.label): \(rec == nil ? "add level, ceiling height, floor depth, roof slope" : "done")",
                              systemImage: rec == nil ? "plus.circle" : "checkmark.circle")
                    }
                }
            }
            Button("Add a building") { editing = .building(nil) }.disabled(vm.isSealed)
        }
        .sheet(item: $editing) { FormRouter(vm: vm, target: $0) }
    }
}

struct WallTypesStepView: View {
    let vm: VisitViewModel
    @State private var editing: EditTarget?

    var body: some View {
        Section("Wall types") {
            ForEach(vm.draft.floorplan.wallTypes, id: \.id) { t in
                Button { editing = .wallType(t) } label: {
                    VStack(alignment: .leading) {
                        Text(t.id).font(.headline)
                        Text(t.values.thicknessIn.map { "Thickness \(Units.inchesText($0))" } ?? "Thickness not checked")
                        Text("Measured at \(t.values.measuredAtWallID)").font(.caption)
                    }
                }
            }
            Button("Add a wall type") { editing = .wallType(nil) }.disabled(vm.isSealed)
            if vm.draft.floorplan.walls.isEmpty {
                Text("Walls come from the room scans. Scan the room with the opening first (Rooms), then come back "
                     + "to pick the wall you measured at.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .sheet(item: $editing) { FormRouter(vm: vm, target: $0) }
    }
}

struct RoomsStepView: View {
    let vm: VisitViewModel
    @State private var floor: FloorID = .first
    @State private var editing: EditTarget?

    var body: some View {
        let fp = vm.draft.floorplan
        Section("Scan") {
            Picker("Floor", selection: $floor) {
                ForEach(FloorID.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            RoomScanLauncher(vm: vm, floor: floor)
            if vm.buildingID.isEmpty { Text("Set up the building first.").font(.caption).foregroundStyle(Brand.warning) }
        }
        Section("Rooms (\(fp.rooms.count))") {
            ForEach(fp.rooms, id: \.id) { r in
                Button { editing = .room(r) } label: {
                    // B7: name and ceiling one above the other: an open-space name ("Living room / Dining room")
                    // left too little room on an iPhone row.
                    VStack(alignment: .leading) {
                        Text("\(r.id) \(r.values.name)")
                        Text(r.values.ceilingHeightFt.map { "Ceiling \(Units.feetInches($0))" } ?? "Ceiling: reason given")
                            .font(.caption)
                    }
                }
            }
        }
        Section("Walls (\(fp.walls.count)): type, removal, bearing") {
            ForEach(fp.walls, id: \.id) { w in
                Button { editing = .wall(w) } label: {
                    VStack(alignment: .leading) {
                        Text(vm.wallLabel(w.id))
                        HStack {
                            Text(w.values.wallTypeID ?? (WallAssignment.isAssigned(w) ? "Type: reason given" : "Type: not assigned"))
                                .foregroundStyle(WallAssignment.isAssigned(w) ? Color.secondary : Brand.warning)
                            if w.values.status == .toBeRemoved { Text("To be removed").foregroundStyle(Brand.error) }
                            if w.values.bearing == true { Text("Bearing") }
                        }
                        .font(.caption)
                    }
                }
            }
        }
        Section("Doors and windows (\(fp.openings.count))") {
            ForEach(fp.openings, id: \.id) { o in
                Button("\(o.id) \(o.values.kind.rawValue) in \(o.values.wallID)") { editing = .opening(o.values.kind, o.values.wallID, o) }
            }
            Menu("Add an opening") {
                ForEach([OpeningKind.door, .window, .opening], id: \.self) { k in
                    Button(k.rawValue.capitalized) { editing = .opening(k, nil, nil) }
                }
            }
            .disabled(vm.isSealed || fp.walls.isEmpty)
        }
        .sheet(item: $editing) { FormRouter(vm: vm, target: $0) }
    }
}

struct StructureStepView: View {
    let vm: VisitViewModel
    @State private var editing: EditTarget?
    @State private var floor: FloorID = .first

    var body: some View {
        let s = vm.draft.structure
        Section("Framing members (\(s.members.count))") {
            ForEach(s.members, id: \.id) { m in
                Button { editing = .member(m.values.type, m.values.floorID, m) } label: {
                    Text("\(m.id) \(m.values.type.label), \(m.values.location): \(m.values.nominal ?? "size not checked")")
                }
            }
            Picker("Floor", selection: $floor) { ForEach(FloorID.allCases, id: \.self) { Text($0.label).tag($0) } }
            Menu("Add a member") {
                ForEach(MemberType.allCases, id: \.self) { t in
                    Button("\(t.label): \(t.help)") { editing = .member(t, floor, nil) }
                }
            }
            .disabled(vm.isSealed)
        }
        RecordListSection(title: "Foundation", items: s.foundations.map { ($0.id, "\($0.id) \($0.values.type?.label ?? "type not checked"), \($0.values.location)") },
                          onOpen: { id in editing = .foundation(s.foundations.first { $0.id == id }) },
                          onAdd: { editing = .foundation(nil) }, readOnly: vm.isSealed)
        RecordListSection(title: "Wall sheathing (where visible)", items: s.sheathing.map { ($0.id, "\($0.id) \($0.values.material?.rawValue ?? "not checked")") },
                          onOpen: { id in editing = .sheathing(s.sheathing.first { $0.id == id }) },
                          onAdd: { editing = .sheathing(nil) }, readOnly: vm.isSealed)
        Section("Hold-downs and straps (where visible)") {
            ForEach(s.hardware, id: \.id) { h in
                Button("\(h.id) \(h.values.kind.rawValue) \(h.values.label ?? "")") { editing = .hardware(h.values.kind, h) }
            }
            Menu("Add hardware") {
                ForEach(HardwareKind.allCases, id: \.self) { k in Button(k.rawValue) { editing = .hardware(k, nil) } }
            }
            .disabled(vm.isSealed)
        }
        RecordListSection(title: "Roofing", items: s.roofing.map { ($0.id, "\($0.id) \($0.values.material?.rawValue ?? "not checked")") },
                          onOpen: { id in editing = .roofing(s.roofing.first { $0.id == id }) },
                          onAdd: { editing = .roofing(nil) }, readOnly: vm.isSealed || vm.buildingID.isEmpty)
        RecordListSection(title: "Chimney", items: s.chimneys.map { ($0.id, "\($0.id) \($0.values.material?.rawValue ?? "not checked")") },
                          onOpen: { id in editing = .chimney(s.chimneys.first { $0.id == id }) },
                          onAdd: { editing = .chimney(nil) }, readOnly: vm.isSealed,
                          footer: "No chimney? Close the chimney item below with \"Not present\".")
        Section("Roof slope") {
            Text("Roof slope is on each floor's details (Building setup).").font(.caption)
        }
        .sheet(item: $editing) { FormRouter(vm: vm, target: $0) }
    }
}

/// A list of records with an Add button.
struct RecordListSection: View {
    let title: String
    let items: [(String, String)]
    let onOpen: (String) -> Void
    let onAdd: () -> Void
    let readOnly: Bool
    var footer: String? = nil

    var body: some View {
        Section {
            ForEach(items, id: \.0) { item in Button(item.1) { onOpen(item.0) } }
            Button("Add", action: onAdd).disabled(readOnly)
        } header: { Text(title) } footer: { if let footer { Text(footer) } }
    }
}

struct SiteStepView: View {
    let vm: VisitViewModel
    @State private var editing: EditTarget?

    var body: some View {
        let s = vm.draft.site
        RecordListSection(title: "Ground slope", items: s.groundSlopes.map { ($0.id, "\($0.id) near \($0.values.nearWallID): drop \($0.values.dropFt.map(Units.feetInches) ?? "not checked")") },
                          onOpen: { id in editing = .groundSlope(s.groundSlopes.first { $0.id == id }) },
                          onAdd: { editing = .groundSlope(nil) }, readOnly: vm.isSealed || vm.buildingID.isEmpty)
        Section {
            ForEach(s.propertyLines, id: \.id) { p in
                Button("\(p.id) \(p.values.side.rawValue): \(p.values.distanceFt.map(Units.feetInches) ?? "not taped") (\(p.values.identifiedBy.label))") {
                    editing = .propertyLine(p.values.side, p)
                }
            }
            Menu("Add a property line") {
                ForEach(PropertyLineSide.allCases, id: \.self) { side in
                    Button(side.rawValue.capitalized) { editing = .propertyLine(side, nil) }
                }
            }
            .disabled(vm.isSealed)
        } header: { Text("Property lines") } footer: { Text(PropertyLineForm.help) }
        RecordListSection(title: "Structures within about 10 ft", items: s.nearbyStructures.map { ($0.id, "\($0.id) \($0.values.kind): \($0.values.distanceFt.map(Units.feetInches) ?? "not taped")") },
                          onOpen: { id in editing = .nearby(s.nearbyStructures.first { $0.id == id }) },
                          onAdd: { editing = .nearby(nil) }, readOnly: vm.isSealed,
                          footer: "Nothing that close? Close that item below with \"Not present\".")
        Section("Yard") {
            Button(s.yard.photos.isEmpty ? "Add yard photos and a note" : "Yard: \(s.yard.photos.count) photo(s)") { editing = .yard }
        }
        .sheet(item: $editing) { FormRouter(vm: vm, target: $0) }
    }
}

struct UtilitiesStepView: View {
    let vm: VisitViewModel
    @State private var editing: EditTarget?

    var body: some View {
        Section("Utilities: photo, note and the wall each is on") {
            ForEach(UtilityKind.allCases, id: \.self) { k in
                let rec = vm.draft.site.utilities.first { $0.values.kind == k }
                Button { editing = .utility(k, rec) } label: {
                    HStack {
                        Image(systemName: rec == nil ? "circle" : "checkmark.circle.fill").foregroundStyle(rec == nil ? Color.secondary : Brand.success)
                        VStack(alignment: .leading) {
                            Text(k.label)
                            Text(rec.map { r in r.values.wallID.map { "On \(vm.wallLabel($0))" } ?? "Wall: reason given" } ?? k.help)
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .sheet(item: $editing) { FormRouter(vm: vm, target: $0) }
    }
}

struct MeasurementsStepView: View {
    let vm: VisitViewModel
    @State private var editing: EditTarget?

    var body: some View {
        let ms = vm.draft.measurements.measurements
        Section {
            ForEach(ms, id: \.id) { m in
                Button { editing = .measurement(m.values.kind, m) } label: {
                    VStack(alignment: .leading) {
                        Text("\(m.id) \(m.values.kind.label)")
                        Text("\(m.values.from) → \(m.values.to): \(m.values.lengthFt.map(Units.feetInches) ?? "not taped")").font(.caption)
                        if let d = m.values.differenceIn { Text("Tape minus scan: \(Units.inchesText(d))").font(.caption) }
                    }
                }
            }
            Button("Add a tape check") { editing = .measurement(.tapeCheck, nil) }.disabled(vm.isSealed || vm.buildingID.isEmpty)
            Menu("Add another measurement") {
                ForEach([MeasurementKind.span, .height, .opening, .other], id: \.self) { k in
                    Button(k.label) { editing = .measurement(k, nil) }
                }
            }
            .disabled(vm.isSealed)
        } header: { Text("Tape measurements") } footer: { Text(MeasurementForm.help) }
        .sheet(item: $editing) { FormRouter(vm: vm, target: $0) }
    }
}

struct QuestionsStepView: View {
    let vm: VisitViewModel
    @State private var editing: EditTarget?

    var body: some View {
        let list = QuestionListModel(draft: vm.draft, log: nil)
        Section(list.questionSetID.map { "Question set \($0)" } ?? "Questions") {
            if list.isEmpty { Text(QuestionText.noQuestions).foregroundStyle(.secondary) }
            ForEach(list.rows) { row in
                Button { editing = .question(row.key) } label: {
                    HStack(alignment: .top) {
                        Image(systemName: icon(row.state)).foregroundStyle(color(row.state))
                        VStack(alignment: .leading) {
                            Text(row.question)
                            if let t = row.unknownType { Text("Answer type \"\(t)\" is new to this app: answer in words.").font(.caption) }
                            if case .closedWithReason(let r) = row.state { Text("Not answered: \(r)").font(.caption) }
                            if case .problem(let p) = row.state { Text(p.joined(separator: "; ")).font(.caption).foregroundStyle(Brand.error) }
                        }
                    }
                }
            }
        }
        .onAppear { _ = QuestionListModel(draft: vm.draft, log: vm.deps.log) } // logs unknown answer types
        .sheet(item: $editing) { FormRouter(vm: vm, target: $0) }
    }

    private func icon(_ s: QuestionListModel.RowState) -> String {
        switch s { case .open: return "circle"; case .answered: return "checkmark.circle.fill"
        case .closedWithReason: return "xmark.circle"; case .problem: return "exclamationmark.triangle" }
    }
    private func color(_ s: QuestionListModel.RowState) -> Color {
        switch s { case .open: return .secondary; case .answered: return Brand.success; case .closedWithReason: return Brand.warning
        case .problem: return Brand.error }
    }
}

/// C-07 Review: every item done / closed with a reason / missing; the gate's problems; Seal.
struct ReviewStepView: View {
    let vm: VisitViewModel
    @State private var closing: ChecklistEntry?
    @State private var confirmSeal = false
    @State private var linking = false

    var body: some View {
        let model = ReviewModel(draft: vm.draft, gate: vm.deps.reviewGate)
        let c = model.counts
        Section("Summary") {
            Text("\(c.done) done · \(c.closed) closed with a reason · \(c.missing) missing")
            if model.isSealed {
                Label("Sealed. This visit can't change; start a correction from the Visits tab.", systemImage: "lock.fill")
            }
        }
        .sheet(item: Binding(get: { closing.map(IdentifiedEntry.init) }, set: { closing = $0?.entry })) { e in
            CloseItemSheet(vm: vm, item: e.entry)
        }
        .sheet(isPresented: $linking, onDismiss: { vm.refresh() }) {
            LinkProjectSheet(app: vm.app, visitID: vm.draft.visitID) { vm.refresh() }
        }
        if !model.outcome.blocking.isEmpty {
            Section("Can't seal yet") {
                ForEach(model.outcome.blocking, id: \.self) { Text($0).foregroundStyle(Brand.error).font(.callout) }
            }
        }
        if !model.outcome.warnings.isEmpty {
            Section("Worth a look") {
                ForEach(model.outcome.warnings, id: \.self) { Text($0).foregroundStyle(Brand.warning).font(.callout) }
                if vm.draft.project.projectNumber == nil && !vm.isSealed {
                    Button("Link to a project now") { linking = true }
                }
            }
        }
        ForEach(model.sections) { s in
            Section(s.title) {
                ForEach(s.rows) { row in
                    ChecklistItemRow(vm: vm, item: row.item) { closing = row.item }
                }
            }
        }
        #if DEBUG
        // A8: test builds only. Not compiled into a Release build.
        if !model.isSealed {
            Section {
                Button("TEST: Close all remaining with a reason", role: .destructive) {
                    vm.run { try ReviewModel.debugCloseAllRemaining(writer: vm.writer) }.forEach { vm.errorMessage = $0 }
                }
            } footer: {
                Text("Test builds only. Closes every open item with \"\(ReviewModel.debugCloseAllReason)\" so you can test seal and upload quickly.")
            }
        }
        #endif
        if !model.isSealed {
            Section {
                Button("Seal visit") { confirmSeal = true }
                    .buttonStyle(.borderedProminent)
                    .disabled(!model.outcome.canSeal)
            } footer: {
                Text(model.outcome.canSeal ? "After sealing, nothing can change. The visit then waits to upload."
                     : ErrorCode.reviewRequiredMissing.userMessage)
            }
            .confirmationDialog("Seal this visit?", isPresented: $confirmSeal, titleVisibility: .visible) {
                Button("Seal") {
                    vm.run { try ReviewModel.seal(vm.writer, gate: vm.deps.reviewGate, now: Date(), log: vm.deps.log) }
                        .forEach { vm.errorMessage = $0 }
                    vm.app.visitsRevision += 1
                }
            } message: { Text("Sealing makes the visit read-only. A change after that is a correction (a new visit).") }
        }
    }
}

/// v2 (Agent B, V-B8): "3D scans and video" (docs/V2_IMPLEMENTATION_BRIEF.md §5.1). Shown only with the setting
/// "3D scans and video (v2 test)" on. Rows and words come from VisitFlow's `Scans3DStepModel`. NEEDS DEVICE TEST.
struct Scans3DStepView: View {
    let vm: VisitViewModel

    var body: some View {
        let model = Scans3DStepModel(draft: vm.draft, supported: Scans3DSupport.isSupported)
        if !model.supported {
            Section {
                Text(Scans3DStepModel.unsupportedText).foregroundStyle(.secondary)
            }
        }
        Section(Scans3DStepModel.meshSectionTitle) {
            ForEach(model.startButtons, id: \.self) { kind in MeshScanLauncher(vm: vm, kind: kind) }
            ForEach(model.meshRows) { row in
                Scans3DRow(vm: vm, title: row.title, detail: nil, placement: row.placement, canPlace: row.canPlace,
                           frameID: row.scanFrameID)
            }
        }
        Section(Scans3DStepModel.videoSectionTitle) {
            if model.supported { VideoRecorderLauncher(vm: vm) }
            ForEach(model.videoRows) { row in
                Scans3DRow(vm: vm, title: row.title, detail: row.part, placement: row.placement, canPlace: row.canPlace,
                           frameID: row.scanFrameID)
            }
        }
    }
}

/// One saved mesh scan or video: "MESH-1 · Exterior · 6 min", its placement, and "Place in building" when not placed.
struct Scans3DRow: View {
    let vm: VisitViewModel
    let title: String
    let detail: String?
    let placement: String
    let canPlace: Bool
    let frameID: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
            if let detail { Text(detail).font(.caption).foregroundStyle(.secondary) }
            Text(placement).font(.caption)
                .foregroundStyle(placement == Scans3DStepModel.placedText ? Color.secondary : Brand.warning)
            if canPlace, let frameID, !vm.isSealed, Scans3DSupport.isSupported {
                PlaceInBuildingLauncher(vm: vm, frameID: frameID)
            }
        }
    }
}
