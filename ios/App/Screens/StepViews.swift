import CaptureModels
import SwiftUI
import VisitFlow

// The content of each visit step (inside StepContainer's Form). Forms open as sheets through FormRouter.
// Records show by plain name (UX-S11) and can be swiped to delete while the visit is open (UX-S1).

// MARK: shared pieces

/// Swipe to delete a record, asked first; says why when it can't be deleted (UX-S1).
struct DeleteSwipe: ViewModifier {
    let vm: VisitViewModel
    let id: String
    @State private var confirm = false
    @State private var problem: String?

    func body(content: Content) -> some View {
        content
            .swipeActions(edge: .trailing) {
                if !vm.isSealed {
                    Button {
                        if let why = Removal.blocker(id, in: vm.draft) { problem = why } else { confirm = true }
                    } label: { Label("Delete", systemImage: "trash") }
                    .tint(Brand.error)
                }
            }
            .confirmationDialog("Delete \(vm.name(id))?", isPresented: $confirm, titleVisibility: .visible) {
                Button("Delete", role: .destructive) { problem = vm.remove(id) }
                Button("Keep it", role: .cancel) {}
            } message: { Text("It is removed from this visit. Checklist items it completed go back to \"to do\".") }
            .alert("Can't delete", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                Button("OK", role: .cancel) { problem = nil }
            } message: { Text(problem ?? "") }
    }
}

extension View {
    func deleteSwipe(_ vm: VisitViewModel, _ id: String) -> some View { modifier(DeleteSwipe(vm: vm, id: id)) }
}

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

// MARK: Arrive

/// Arrive: GPS, date and time by themselves (UX-S4); street-front and address-number photos.
/// NEEDS DEVICE TEST (GPS, camera).
struct ArriveStepView: View {
    let vm: VisitViewModel
    @State private var reason = Arrive.noFixReason

    var body: some View {
        let s = vm.arrivalStatus
        Section("GPS, date and time") {
            Label(ArrivalGPS.text(s), systemImage: icon(s)).foregroundStyle(color(s))
            if let g = vm.draft.arrivalGPS, let hint = Arrive.accuracyHint(g) {
                Text(hint).font(.callout).foregroundStyle(Brand.warning)
            }
            if !vm.isSealed {
                if s == .locating {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 44)
                } else {
                    Button(ArrivalGPS.retryTitle(s)) { Task { await vm.recordArrival(force: true) } }
                        .frame(minHeight: 44)
                }
                if ArrivalGPS.offersNoGPS(s) {
                    TextField("Why is there no GPS?", text: $reason).frame(minHeight: 44)
                    Button("Save without GPS") {
                        vm.run { try Arrive.record(vm.writer, fix: nil, reason: reason, now: Date()) }
                            .forEach { vm.show($0) }
                    }
                    .frame(minHeight: 44)
                }
            }
        }
        Section("Photos") {
            PhotoItemRow(vm: vm, title: "Street-front photo", itemID: Arrive.streetFrontItem)
            PhotoItemRow(vm: vm, title: "Address number photo", itemID: Arrive.addressNumberItem)
        }
    }

    private func icon(_ s: ArrivalGPS.Status) -> String {
        switch s {
        case .recorded: return "location.fill"
        case .locating, .waiting: return "location"
        case .noGPS, .failed: return "location.slash"
        }
    }

    private func color(_ s: ArrivalGPS.Status) -> Color {
        switch s {
        case .recorded: return Brand.success
        case .failed: return Brand.warning
        default: return .primary
        }
    }
}

/// A checklist item answered by a photo: status, thumbnails, and a button to take it.
struct PhotoItemRow: View {
    let vm: VisitViewModel
    let title: String
    let itemID: String
    var body: some View {
        let ids = vm.draft.photos.filter { $0.checklistItemIDs.contains(itemID) }.map(\.id)
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: ids.isEmpty ? "circle" : "checkmark.circle.fill")
                    .foregroundStyle(ids.isEmpty ? Color.secondary : Brand.success)
                    .accessibilityLabel(ids.isEmpty ? "To do" : "Done")
                Text(title)
                Spacer()
                TakePhotoButton(vm: vm, title: ids.isEmpty ? "Take photo" : "Another", checklistItemIDs: [itemID]) { _ in
                    vm.refresh()
                }
                .buttonStyle(.bordered)
            }
            MediaStrip(vm: vm, photoIDs: ids)
        }
    }
}

// MARK: Building

struct BuildingStepView: View {
    let vm: VisitViewModel
    @State private var editing: EditTarget?

    var body: some View {
        let fp = vm.draft.floorplan
        Section {
            ForEach(fp.buildings, id: \.id) { b in
                Button { editing = .building(b) } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(b.values.name).font(.headline).foregroundStyle(.primary)
                            Spacer()
                            Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary)
                        }
                        line("Origin", b.values.origin)
                        line("x runs", b.values.xAxis)
                        line("y runs", b.values.yAxis)
                        if let n = b.values.northAngleDeg {
                            Text("North angle: \(Int(n.rounded()))°").font(.callout).foregroundStyle(.secondary)
                        } else if let r = b.evidence.nullReasons["north_angle_deg"] {
                            Text("North angle: can't check (\(r))").font(.callout).foregroundStyle(.secondary)
                        } else {
                            Text("North angle: not set yet").font(.callout).foregroundStyle(Brand.warning)
                        }
                    }
                    .frame(minHeight: 44)
                }
                .deleteSwipe(vm, b.id)
                ForEach(b.values.floorIDs, id: \.self) { f in
                    let rec = fp.floors.first { $0.id == f.rawValue }
                    Button { editing = .floor(f, b.id, rec) } label: {
                        Label(rec == nil ? "\(f.label): add level, ceiling height, floor depth, roof slope"
                                         : "\(f.label): details recorded",
                              systemImage: rec == nil ? "plus.circle" : "checkmark.circle.fill")
                            .frame(minHeight: 44, alignment: .leading)
                    }
                }
            }
            Button("Add another building (e.g. a detached garage)") { editing = .building(nil) }
                .disabled(vm.isSealed)
                .frame(minHeight: 44)
        } header: { Text("Buildings") } footer: {
            Text("Tap the building to pick the origin corner, the x and y directions and the north angle.")
        }
        .sheet(item: $editing) { FormRouter(vm: vm, target: $0) }
    }

    private func line(_ label: String, _ value: String) -> some View {
        Text("\(label): \(value.isEmpty ? "not picked yet" : value)")
            .font(.callout)
            .foregroundStyle(value.isEmpty ? Brand.warning : .secondary)
    }
}

// MARK: Wall types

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

struct WallTypesStepView: View {
    let vm: VisitViewModel
    @State private var editing: EditTarget?

    var body: some View {
        let fp = vm.draft.floorplan
        Section {
            if fp.wallTypes.isEmpty {
                Text("No wall types yet. Most houses have one for outside walls and one for inside walls.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            ForEach(fp.wallTypes, id: \.id) { t in
                let used = fp.walls.filter { $0.values.wallTypeID == t.id }.count
                RecordRow(title: DisplayNames.wallType(t),
                          detail: "Measured at \(t.values.measuredAtWallID.isEmpty ? "no wall" : vm.wallLabel(t.values.measuredAtWallID)) · "
                            + "\(used) wall\(used == 1 ? "" : "s")",
                          attention: t.values.thicknessIn == nil) { editing = .wallType(t) }
                    .deleteSwipe(vm, t.id)
            }
            Button("Add a wall type") { editing = .wallType(nil) }
                .disabled(vm.isSealed || fp.walls.isEmpty)
                .frame(minHeight: 44)
            DisabledReason(text: fp.walls.isEmpty ? "Scan the room with the door or window you measure at first "
                           + "(Rooms step), then come back to pick that wall." : nil)
        } header: { Text("Wall types") }
        .sheet(item: $editing) { FormRouter(vm: vm, target: $0) }
        if !fp.wallTypes.isEmpty && !fp.walls.isEmpty {
            Section {
                WallBulkMenu(vm: vm)
            } header: { Text("Give many walls a type at once") } footer: {
                Text("Then open the few walls that are different (Rooms step) and change them.")
            }
        }
    }
}

// MARK: Rooms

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
            .frame(minHeight: 44)
            RoomScanLauncher(vm: vm, floor: floor)
            DisabledReason(text: vm.buildingID.isEmpty ? "Add a building first (Building setup)." : nil)
        }
        Section("Rooms (\(fp.rooms.count))") {
            if fp.rooms.isEmpty {
                Text("No rooms yet. Tap Scan a room and walk around the room slowly.").font(.callout).foregroundStyle(.secondary)
            }
            ForEach(fp.rooms, id: \.id) { r in
                RecordRow(title: DisplayNames.room(r, in: vm.draft),
                          detail: r.values.ceilingHeightFt.map { "Ceiling \(Units.feetInches($0))" }
                            ?? (r.evidence.nullReasons["ceiling_height_ft"].map { "Ceiling: can't check (\($0))" }
                                ?? "Ceiling height: not set yet"),
                          attention: r.values.ceilingHeightFt == nil && r.evidence.nullReasons["ceiling_height_ft"] == nil) {
                    editing = .room(r)
                }
            }
        }
        if !fp.walls.isEmpty && !fp.wallTypes.isEmpty && !vm.isSealed {
            Section { WallBulkMenu(vm: vm) }
        }
        // UX-S6: walls by room, by plain name; each shows its type.
        ForEach(WallBulk.groups(vm.draft)) { g in
            Section("Walls: \(g.title)") {
                ForEach(g.wallIDs, id: \.self) { id in
                    if let w = fp.walls.first(where: { $0.id == id }) {
                        RecordRow(title: DisplayNames.wallPlace(w, in: vm.draft) + ", " + Units.feetInches(w.values.lengthFt),
                                  detail: wallDetail(w), attention: !WallAssignment.isAssigned(w)) { editing = .wall(w) }
                    }
                }
            }
        }
        Section("Doors and windows (\(fp.openings.count))") {
            ForEach(fp.openings, id: \.id) { o in
                RecordRow(title: vm.name(o.id),
                          detail: o.values.widthFt.map { "\(Units.feetInches($0)) wide" }) {
                    editing = .opening(o.values.kind, o.values.wallID, o)
                }
                .deleteSwipe(vm, o.id)
            }
            Menu("Add a door or window") {
                ForEach([OpeningKind.door, .window, .opening], id: \.self) { k in
                    Button(k.label) { editing = .opening(k, nil, nil) }
                }
            }
            .disabled(vm.isSealed || fp.walls.isEmpty)
            .frame(minHeight: 44)
            DisabledReason(text: fp.walls.isEmpty ? "Scan a room first: doors and windows go in its walls." : nil)
        }
        .sheet(item: $editing) { FormRouter(vm: vm, target: $0) }
    }

    private func wallDetail(_ w: Record<WallValues>) -> String {
        var parts = [w.values.side.label, WallBulk.typeText(w, in: vm.draft)]
        if w.values.status == .toBeRemoved { parts.append("to be removed") }
        if w.values.bearing == true { parts.append("bearing") }
        return parts.joined(separator: " · ")
    }
}

// MARK: Structure

/// A list of records by plain name, with Add and swipe to delete.
struct RecordListSection: View {
    let vm: VisitViewModel
    let title: String
    let ids: [String]
    var detail: (String) -> String? = { _ in nil }
    let onOpen: (String) -> Void
    var addTitle = "Add"
    let onAdd: () -> Void
    var disabledReason: String? = nil
    var footer: String? = nil

    var body: some View {
        Section {
            ForEach(ids, id: \.self) { id in
                RecordRow(title: vm.name(id), detail: detail(id)) { onOpen(id) }
                    .deleteSwipe(vm, id)
            }
            Button(addTitle, action: onAdd)
                .disabled(vm.isSealed || disabledReason != nil)
                .frame(minHeight: 44)
            DisabledReason(text: vm.isSealed ? nil : disabledReason)
        } header: { Text(title) } footer: { if let footer { Text(footer) } }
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
                RecordRow(title: vm.name(m.id), detail: m.values.nominal.map { "Size \($0)" } ?? "Size not checked") {
                    editing = .member(m.values.type, m.values.floorID, m)
                }
                .deleteSwipe(vm, m.id)
            }
            Picker("On floor", selection: $floor) { ForEach(FloorID.allCases, id: \.self) { Text($0.label).tag($0) } }
                .frame(minHeight: 44)
            Menu("Add a framing member") {
                ForEach(MemberType.allCases, id: \.self) { t in
                    Button("\(t.label): \(t.help)") { editing = .member(t, floor, nil) }
                }
            }
            .disabled(vm.isSealed)
            .frame(minHeight: 44)
        }
        .sheet(item: $editing) { FormRouter(vm: vm, target: $0) }
        RecordListSection(vm: vm, title: "Foundation", ids: s.foundations.map(\.id),
                          onOpen: { id in editing = .foundation(s.foundations.first { $0.id == id }) },
                          addTitle: "Add a foundation", onAdd: { editing = .foundation(nil) })
        RecordListSection(vm: vm, title: "Wall sheathing (where visible)", ids: s.sheathing.map(\.id),
                          onOpen: { id in editing = .sheathing(s.sheathing.first { $0.id == id }) },
                          addTitle: "Add sheathing", onAdd: { editing = .sheathing(nil) })
        Section("Hold-downs and straps (where visible)") {
            ForEach(s.hardware, id: \.id) { h in
                RecordRow(title: vm.name(h.id), detail: h.values.location.isEmpty ? nil : h.values.location) {
                    editing = .hardware(h.values.kind, h)
                }
                .deleteSwipe(vm, h.id)
            }
            Menu("Add hardware") {
                ForEach(HardwareKind.allCases, id: \.self) { k in Button(k.label) { editing = .hardware(k, nil) } }
            }
            .disabled(vm.isSealed)
            .frame(minHeight: 44)
        }
        RecordListSection(vm: vm, title: "Roofing", ids: s.roofing.map(\.id),
                          onOpen: { id in editing = .roofing(s.roofing.first { $0.id == id }) },
                          addTitle: "Add roofing", onAdd: { editing = .roofing(nil) },
                          disabledReason: vm.buildingID.isEmpty ? "Add a building first (Building setup)." : nil,
                          footer: "Roof slope is in each floor's details (Building setup).")
        RecordListSection(vm: vm, title: "Chimney", ids: s.chimneys.map(\.id),
                          onOpen: { id in editing = .chimney(s.chimneys.first { $0.id == id }) },
                          addTitle: "Add a chimney", onAdd: { editing = .chimney(nil) },
                          footer: "No chimney? Under Still to do at the top, tap \"Can't do this? Give a reason\" "
                            + "for the chimney and pick \"Not present\".")
    }
}

// MARK: Site

struct SiteStepView: View {
    let vm: VisitViewModel
    @State private var editing: EditTarget?

    var body: some View {
        let s = vm.draft.site
        RecordListSection(vm: vm, title: "Ground slope", ids: s.groundSlopes.map(\.id),
                          detail: { id in s.groundSlopes.first { $0.id == id }?.values.dropFt.map { "Drop \(Units.feetInches($0))" } ?? "Drop not taped" },
                          onOpen: { id in editing = .groundSlope(s.groundSlopes.first { $0.id == id }) },
                          addTitle: "Add a ground slope", onAdd: { editing = .groundSlope(nil) },
                          disabledReason: vm.buildingID.isEmpty ? "Add a building first (Building setup)." : nil)
        Section {
            ForEach(s.propertyLines, id: \.id) { p in
                RecordRow(title: vm.name(p.id),
                          detail: "\(p.values.distanceFt.map(Units.feetInches) ?? "not taped") · \(p.values.identifiedBy.label)") {
                    editing = .propertyLine(p.values.side, p)
                }
                .deleteSwipe(vm, p.id)
            }
            Menu("Add a property line") {
                ForEach(PropertyLineSide.allCases, id: \.self) { side in
                    Button(side.label) { editing = .propertyLine(side, nil) }
                }
            }
            .disabled(vm.isSealed)
            .frame(minHeight: 44)
        } header: { Text("Property lines") } footer: { Text(PropertyLineForm.help) }
        RecordListSection(vm: vm, title: "Structures within about 10 ft", ids: s.nearbyStructures.map(\.id),
                          detail: { id in s.nearbyStructures.first { $0.id == id }?.values.distanceFt.map { "\(Units.feetInches($0)) away" } ?? "Distance not taped" },
                          onOpen: { id in editing = .nearby(s.nearbyStructures.first { $0.id == id }) },
                          addTitle: "Add a nearby structure", onAdd: { editing = .nearby(nil) },
                          footer: "Nothing that close? Under Still to do at the top, give that item the reason \"Not present\".")
        Section("Yard") {
            RecordRow(title: s.yard.photos.isEmpty ? "Add yard photos and a note" : "Yard",
                      detail: s.yard.photos.isEmpty ? nil : "\(s.yard.photos.count) photo\(s.yard.photos.count == 1 ? "" : "s")") {
                editing = .yard
            }
        }
        .sheet(item: $editing) { FormRouter(vm: vm, target: $0) }
    }
}

// MARK: Utilities

struct UtilitiesStepView: View {
    let vm: VisitViewModel
    @State private var editing: EditTarget?

    var body: some View {
        Section("Utilities: photo, note and the wall each is on") {
            ForEach(UtilityKind.allCases, id: \.self) { k in
                let rec = vm.draft.site.utilities.first { $0.values.kind == k }
                Button { editing = .utility(k, rec) } label: {
                    HStack {
                        Image(systemName: rec == nil ? "circle" : "checkmark.circle.fill")
                            .foregroundStyle(rec == nil ? Color.secondary : Brand.success)
                            .accessibilityLabel(rec == nil ? "To do" : "Recorded")
                        VStack(alignment: .leading, spacing: 2) {
                            Text(k.label).foregroundStyle(.primary)
                            Text(rec.map { r in r.values.wallID.map { "On \(vm.wallLabel($0))" } ?? "Wall: can't check" } ?? k.help)
                                .font(.callout).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary)
                    }
                    .frame(minHeight: 44)
                }
                .modifier(OptionalDeleteSwipe(vm: vm, id: rec?.id))
            }
        }
        .sheet(item: $editing) { FormRouter(vm: vm, target: $0) }
    }
}

/// Swipe to delete only when there is a record.
struct OptionalDeleteSwipe: ViewModifier {
    let vm: VisitViewModel
    let id: String?
    @ViewBuilder func body(content: Content) -> some View {
        if let id { content.deleteSwipe(vm, id) } else { content }
    }
}

// MARK: Tape checks

struct MeasurementsStepView: View {
    let vm: VisitViewModel
    @State private var editing: EditTarget?

    var body: some View {
        let ms = vm.draft.measurements.measurements
        Section {
            ForEach(ms, id: \.id) { m in
                RecordRow(title: vm.name(m.id),
                          detail: [m.values.lengthFt.map(Units.feetInches) ?? "not taped",
                                   m.values.differenceIn.map { "tape minus scan \(Units.inchesText($0))" }]
                            .compactMap { $0 }.joined(separator: " · ")) {
                    editing = .measurement(m.values.kind, m)
                }
                .deleteSwipe(vm, m.id)
            }
            Button("Add a tape check") { editing = .measurement(.tapeCheck, nil) }
                .disabled(vm.isSealed || vm.buildingID.isEmpty)
                .frame(minHeight: 44)
            DisabledReason(text: vm.buildingID.isEmpty && !vm.isSealed ? "Add a building first (Building setup)." : nil)
            Menu("Add another measurement") {
                ForEach([MeasurementKind.span, .height, .opening, .other], id: \.self) { k in
                    Button(k.label) { editing = .measurement(k, nil) }
                }
            }
            .disabled(vm.isSealed)
            .frame(minHeight: 44)
        } header: { Text("Tape measurements") } footer: { Text(MeasurementForm.help) }
        .sheet(item: $editing) { FormRouter(vm: vm, target: $0) }
    }
}

// MARK: Office questions

struct QuestionsStepView: View {
    let vm: VisitViewModel
    @State private var editing: EditTarget?

    var body: some View {
        let list = QuestionListModel(draft: vm.draft, log: nil)
        Section("Questions from the office") {
            if list.isEmpty { Text(QuestionText.noQuestions).foregroundStyle(.secondary) }
            ForEach(list.rows) { row in
                Button { editing = .question(row.key) } label: {
                    HStack(alignment: .top) {
                        Image(systemName: icon(row.state)).foregroundStyle(color(row.state))
                            .accessibilityLabel(stateText(row.state))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.question).foregroundStyle(.primary)
                            if row.unknownType != nil { Text("New kind of answer for this app: answer in words.").font(.callout) }
                            if case .closedWithReason(let r) = row.state { Text("Not answered: \(r)").font(.callout) }
                            if case .problem(let p) = row.state {
                                Text(p.joined(separator: "; ")).font(.callout).foregroundStyle(Brand.error)
                            }
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary)
                    }
                    .frame(minHeight: 44)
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
    private func stateText(_ s: QuestionListModel.RowState) -> String {
        switch s { case .open: return "Not answered yet"; case .answered: return "Answered"
        case .closedWithReason: return "Closed with a reason"; case .problem: return "Needs fixing" }
    }
}

// MARK: Review and finish

/// C-07 Review: what is still missing first (each line opens its step), then finish and lock (UX-S10, S12, S16).
struct ReviewStepView: View {
    let vm: VisitViewModel
    @State private var closing: ChecklistEntry?
    @State private var confirmFinish = false
    @State private var linking = false

    var body: some View {
        let model = ReviewModel(draft: vm.draft, gate: vm.deps.reviewGate)
        let todo = model.todo(in: vm.draft)
        let c = model.counts
        if model.isSealed {
            FinishedSection(vm: vm, linking: $linking)
                .sheet(isPresented: $linking, onDismiss: { vm.refresh() }) {
                    LinkProjectSheet(app: vm.app, visitID: vm.draft.visitID) { vm.refresh() }
                }
        } else {
            Section {
                Text("\(c.done) done · \(c.closed) closed with a reason · \(todo.count) still to do").font(.callout)
            }
            .sheet(item: Binding(get: { closing.map(IdentifiedEntry.init) }, set: { closing = $0?.entry })) { e in
                CloseItemSheet(vm: vm, item: e.entry)
            }
            .sheet(isPresented: $linking, onDismiss: { vm.refresh() }) {
                LinkProjectSheet(app: vm.app, visitID: vm.draft.visitID) { vm.refresh() }
            }
            Section {
                if todo.isEmpty {
                    Label("Nothing missing. You can finish the visit.", systemImage: "checkmark.seal.fill")
                        .foregroundStyle(Brand.success)
                }
                ForEach(todo) { t in
                    VStack(alignment: .leading, spacing: 6) {
                        Button {
                            if let s = t.step { vm.selectedStep = s }
                        } label: {
                            HStack {
                                Image(systemName: "exclamationmark.circle.fill").foregroundStyle(Brand.error)
                                    .accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(t.message).foregroundStyle(.primary)
                                    if let s = t.step { Text("Go to \(s.title)").font(.callout).foregroundStyle(Brand.accent) }
                                }
                                Spacer()
                                if t.step != nil { Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary) }
                            }
                            .frame(minHeight: 44)
                        }
                        .disabled(t.step == nil)
                        if let id = t.itemID, let item = vm.draft.checklist.first(where: { $0.id == id }) {
                            Button("Can't do this? Give a reason") { closing = item }
                                .buttonStyle(.bordered).font(.callout).frame(minHeight: 44)
                        }
                    }
                }
            } header: { Text("Still to do (\(todo.count))") }
            if !model.outcome.warnings.isEmpty {
                Section("Worth a look") {
                    ForEach(model.outcome.warnings, id: \.self) {
                        Text(DisplayNames.clean($0, in: vm.draft))
                            .foregroundStyle(Brand.warning).font(.callout)
                    }
                    if vm.draft.project.projectNumber == nil {
                        Button("Link to a project now") { linking = true }.frame(minHeight: 44)
                    }
                }
            }
            if !model.optionalOpen.isEmpty {
                Section {
                    DisclosureGroup("Nice to have, not done yet (\(model.optionalOpen.count))") {
                        ForEach(model.optionalOpen) { row in ChecklistItemRow(vm: vm, item: row.item) { closing = row.item } }
                    }
                }
            }
            if !model.finished.isEmpty {
                Section {
                    DisclosureGroup("Done or closed (\(model.finished.count))") {
                        ForEach(model.finished) { row in ChecklistItemRow(vm: vm, item: row.item) { closing = row.item } }
                    }
                }
            }
            #if DEBUG
            // A8: test builds only. Not compiled into a Release build.
            if !AppDependencies.screenshotMode {
            Section {
                Button("TEST: Close all remaining with a reason", role: .destructive) {
                    vm.run { try ReviewModel.debugCloseAllRemaining(writer: vm.writer) }.forEach { vm.show($0) }
                }
            } footer: {
                Text("Test builds only. Closes every open item with \"\(ReviewModel.debugCloseAllReason)\" so you can test finishing and upload quickly.")
            }
            }
            #endif
            Section {
                Button("Finish & lock visit") { confirmFinish = true }
                    .buttonStyle(.brandPrimary)
                    .disabled(!model.outcome.canSeal)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            } footer: {
                Text(model.outcome.canSeal
                     ? "Finishing locks the visit: nothing can change after that (a later fix is a correction, a new "
                        + "visit that replaces this one). Then it uploads by itself."
                     : "Can't finish yet: deal with each line under Still to do first (do it, or give a reason).")
            }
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
    }
}

/// UX-S16: after finishing: "Locked – uploading…", Upload now, and Back to visits.
struct FinishedSection: View {
    let vm: VisitViewModel
    @Binding var linking: Bool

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
                Button("Link to project") { linking = true }.buttonStyle(.bordered).frame(minHeight: 44)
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
