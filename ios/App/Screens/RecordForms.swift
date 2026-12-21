import CaptureModels
import FloorPlan
import SwiftUI
import VisitFlow

// C-05 The structured form sheets. Each one edits a VisitFlow form model, which builds and checks the record
// (every value: a value, or "can't check" + a reason). Saving goes through the visit writer (journaled first).

/// What a step wants to open.
enum EditTarget: Identifiable {
    case building(Record<BuildingValues>?)
    case floor(FloorID, String, Record<FloorValues>?)
    case wallType(Record<WallTypeValues>?)
    case wall(Record<WallValues>)
    case opening(OpeningKind, String?, Record<OpeningValues>?)
    case room(Record<RoomValues>)
    case member(MemberType, FloorID, Record<MemberValues>?)
    case foundation(Record<FoundationValues>?)
    case sheathing(Record<SheathingValues>?)
    case hardware(HardwareKind, Record<HardwareValues>?)
    case chimney(Record<ChimneyValues>?)
    case roofing(Record<RoofingValues>?)
    case postSupport(Record<PostSupportValues>?)
    case groundSlope(Record<GroundSlopeValues>?)
    case propertyLine(PropertyLineSide, Record<PropertyLineValues>?)
    case nearby(Record<NearbyStructureValues>?)
    case utility(UtilityKind, Record<UtilityValues>?)
    case measurement(MeasurementKind, Record<MeasurementValues>?)
    case yard
    case question(String)

    var id: String {
        switch self {
        case .building(let r): return "building-\(r?.id ?? "new")"
        case .floor(let f, let b, _): return "floor-\(b)-\(f.rawValue)"
        case .wallType(let r): return "wt-\(r?.id ?? "new")"
        case .wall(let r): return "wall-\(r.id)"
        case .opening(let k, _, let r): return "opening-\(r?.id ?? "new-\(k.rawValue)")"
        case .room(let r): return "room-\(r.id)"
        case .member(let t, _, let r): return "member-\(r?.id ?? "new-\(t.rawValue)")"
        case .foundation(let r): return "foundation-\(r?.id ?? "new")"
        case .sheathing(let r): return "sheathing-\(r?.id ?? "new")"
        case .hardware(let k, let r): return "hardware-\(r?.id ?? "new-\(k.rawValue)")"
        case .chimney(let r): return "chimney-\(r?.id ?? "new")"
        case .roofing(let r): return "roofing-\(r?.id ?? "new")"
        case .postSupport(let r): return "postsupport-\(r?.id ?? "new")"
        case .groundSlope(let r): return "slope-\(r?.id ?? "new")"
        case .propertyLine(let s, let r): return "line-\(r?.id ?? "new-\(s.rawValue)")"
        case .nearby(let r): return "nearby-\(r?.id ?? "new")"
        case .utility(let k, _): return "utility-\(k.rawValue)"
        case .measurement(let k, let r): return "m-\(r?.id ?? "new-\(k.rawValue)")"
        case .yard: return "yard"
        case .question(let k): return "q-\(k)"
        }
    }
}


/// A form's photos and voice notes (new ones are offered for deletion when the form is cancelled).
extension EvidenceInput {
    var media: [String] { photos + notes }
}

/// Two values compared together (a form plus a choice kept outside it).
struct Both<A: Equatable, B: Equatable>: Equatable {
    let a: A
    let b: B
}

struct FormRouter: View {
    let vm: VisitViewModel
    let target: EditTarget

    var body: some View {
        switch target {
        case .building(let r): BuildingFormView(vm: vm, form: r.map(BuildingForm.init(editing:)) ?? BuildingForm())
        case .floor(let f, let b, let r):
            FloorFormView(vm: vm, form: (r.map(FloorForm.init(editing:)) ?? FloorForm(floor: f, buildingID: b))
                .askingForJob(vm.draft))
        case .wallType(let r):
            WallTypeFormView(vm: vm, form: r.map(WallTypeForm.init(editing:)) ?? WallTypeForm(lastUsed: vm.lastUsed))
        case .wall(let r): WallFormView(vm: vm, form: WallForm(editing: r, wallTypes: vm.draft.floorplan.wallTypes))
        case .opening(let k, let w, let r):
            OpeningFormView(vm: vm, form: r.map(OpeningForm.init(editing:)) ?? OpeningForm(kind: k, wallID: w))
        case .room(let r): RoomFormView(vm: vm, form: RoomForm(editing: r))
        case .member(let t, let f, let r):
            MemberFormView(vm: vm, form: (r.map(MemberForm.init(editing:)) ?? MemberForm(type: t, floorID: f, lastUsed: vm.lastUsed))
                .withPlangen(vm.draft))
        case .foundation(let r):
            FoundationFormView(vm: vm, form: (r.map(FoundationForm.init(editing:)) ?? FoundationForm()).askingForJob(vm.draft))
        case .sheathing(let r): SheathingFormView(vm: vm, form: r.map(SheathingForm.init(editing:)) ?? SheathingForm())
        case .hardware(let k, let r): HardwareFormView(vm: vm, form: r.map(HardwareForm.init(editing:)) ?? HardwareForm(kind: k))
        case .chimney(let r):
            ChimneyFormView(vm: vm, form: (r.map(ChimneyForm.init(editing:)) ?? ChimneyForm())
                .withPlangen(vm.draft, buildingID: vm.buildingID))
        case .roofing(let r):
            RoofingFormView(vm: vm, form: r.map(RoofingForm.init(editing:)) ?? RoofingForm(buildingID: vm.buildingID))
        case .postSupport(let r):
            PostSupportFormView(vm: vm, form: r.map(PostSupportForm.init(editing:)) ?? PostSupportForm())
        case .groundSlope(let r):
            GroundSlopeFormView(vm: vm, form: (r.map(GroundSlopeForm.init(editing:)) ?? GroundSlopeForm(buildingID: vm.buildingID))
                .forVisit(vm.draft))
        case .propertyLine(let s, let r):
            PropertyLineFormView(vm: vm, form: (r.map(PropertyLineForm.init(editing:)) ?? PropertyLineForm(side: s)).forVisit(vm.draft))
        case .nearby(let r): NearbyFormView(vm: vm, form: (r.map(NearbyStructureForm.init(editing:)) ?? NearbyStructureForm()).forVisit(vm.draft))
        case .utility(let k, let r): UtilityFormView(vm: vm, form: r.map(UtilityForm.init(editing:)) ?? UtilityForm(kind: k))
        case .measurement(let k, let r):
            MeasurementFormView(vm: vm, form: (r.map(MeasurementForm.init(editing:))
                                ?? MeasurementForm(kind: k, buildingID: k == .tapeCheck ? vm.buildingID : nil))
                .withPlangen(vm.draft))
        case .yard: YardFormView(vm: vm, form: YardForm(vm.draft.site.yard))
        case .question(let key):
            if let q = vm.draft.questions?.siteVisitQuestions.first(where: { $0.key == key }) {
                QuestionFormView(vm: vm, model: QuestionFormModel(question: q,
                                                                 existing: vm.draft.answers.first { $0.key == key }))
            }
        }
    }
}

/// Big tap targets for ready-made words, with a tick on the one picked.
struct PresetButtons: View {
    let options: [String]
    @Binding var text: String
    var body: some View {
        ForEach(options, id: \.self) { o in
            Button { text = o } label: {
                HStack {
                    Image(systemName: text == o ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(text == o ? Brand.accent : Color.secondary)
                    Text(o).foregroundStyle(.primary).multilineTextAlignment(.leading)
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }
            .accessibilityAddTraits(text == o ? .isSelected : [])
        }
    }
}

/// The house from above with its four outside corners: tap the one every distance is measured from.
struct CornerPicker: View {
    @Binding var origin: String
    let xAxis: String
    let yAxis: String

    /// Preset index -> place on the drawing (the street is at the bottom).
    private static let places: [UnitPoint] = [.bottomLeading, .bottomTrailing, .topLeading, .topTrailing]
    private static let names = ["Front-left", "Front-right", "Back-left", "Back-right"]

    var body: some View {
        VStack(spacing: 8) {
            GeometryReader { geo in
                // CGFloat spelled out: Xcode 16 finds the mixed Double/CGFloat version ambiguous.
                let w: CGFloat = min(geo.size.width - 150, 260)
                let h: CGFloat = 130
                let left: CGFloat = (geo.size.width - w) / 2
                let house = CGRect(x: left, y: 34, width: w, height: h)
                RoundedRectangle(cornerRadius: 8).fill(Brand.accent.opacity(0.08))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Brand.teal, lineWidth: 2))
                    .overlay { Image(systemName: "house.fill").font(.title).foregroundStyle(Brand.teal.opacity(0.35)) }
                    .frame(width: w, height: h).position(x: house.midX, y: house.midY)
                if let i = OriginPresets.corners.firstIndex(of: origin) {
                    arrows(from: point(Self.places[i], house))
                }
                ForEach(0..<4, id: \.self) { i in
                    let p = point(Self.places[i], house), on = origin == OriginPresets.corners[i]
                    Button { origin = OriginPresets.corners[i] } label: {
                        Circle().fill(on ? Brand.accent : Color(.systemBackground))
                            .overlay(Circle().strokeBorder(Brand.accent, lineWidth: 2.5))
                            .overlay { if on { Image(systemName: "checkmark").font(.footnote.bold()).foregroundStyle(.white) } }
                            .frame(width: 30, height: 30)
                            .frame(width: 56, height: 56).contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .position(p)
                    .accessibilityLabel("\(Self.names[i]) corner")
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .frame(height: 196)
            Label("Street", systemImage: "car.fill").font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
        }
        .padding(.vertical, 8)
    }

    private func point(_ u: UnitPoint, _ r: CGRect) -> CGPoint { CGPoint(x: r.minX + u.x * r.width, y: r.minY + u.y * r.height) }

    /// x and y from the picked corner, the way they are set now (only for the ready-made directions).
    @ViewBuilder private func arrows(from o: CGPoint) -> some View {
        let dx: CGFloat? = xAxis == OriginPresets.xAxes[0] ? 1 : xAxis == OriginPresets.xAxes[1] ? -1 : nil
        let dy: CGFloat? = yAxis == OriginPresets.yAxes[0] ? -1 : yAxis == OriginPresets.yAxes[1] ? 1 : nil
        if let dx { arrow(o, CGPoint(x: o.x + dx * 58, y: o.y), "x") }
        if let dy { arrow(o, CGPoint(x: o.x, y: o.y + dy * 50), "y") }
    }

    private func arrow(_ a: CGPoint, _ b: CGPoint, _ name: String) -> some View {
        ZStack {
            Path { p in p.move(to: a); p.addLine(to: b) }.stroke(Brand.error, style: StrokeStyle(lineWidth: 3, lineCap: .round))
            Text(name).font(.footnote.bold()).foregroundStyle(.white).frame(width: 20, height: 20)
                .background(Brand.error, in: Circle()).position(b)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct BuildingFormView: View {
    let vm: VisitViewModel
    @State var form: BuildingForm
    @State private var problems: [FormProblem] = []
    @State private var showMore = false
    var body: some View {
        FormSheet(vm: vm, title: "Building setup", problems: $problems, value: form, media: form.evidence.media,
                  method: $form.evidence.method, deleteID: form.original?.id,
                  onSave: { problems = vm.save(form, itemIDs: ["BLD-1"]); return problems.isEmpty }) {
            Section {
                CornerPicker(origin: $form.origin, xAxis: form.xAxis, yAxis: form.yAxis)
                    .frame(maxWidth: .infinity)
                    .onChange(of: form.origin) { _, new in
                        // Picking a corner also sets the usual directions (to the right, and to the back) if none are set.
                        guard OriginPresets.corners.contains(new), form.xAxis.isEmpty, form.yAxis.isEmpty else { return }
                        form.xAxis = OriginPresets.xAxes[0]; form.yAxis = OriginPresets.yAxes[0]
                    }
                FieldProblem(field: "origin")
            } header: { Text("Tap the corner you measure from") } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(form.origin.isEmpty ? "Front-left is the usual choice. Every distance on the plan starts here."
                         : "\(DisplayNames.shortCorner(form.origin)). \(directions)")
                    // D-PG-9: the plan generator draws x left to right, as on the architect's drawing.
                    if BuildingForm.showsDrawingHint(vm.draft) { Text(BuildingForm.drawingHint) }
                }
            }
            Section {
                NumberRow(label: "North angle", input: $form.northAngleDeg, unit: "°",
                          help: "Stand at that corner, face the way x runs, and read your compass (0 to 359).",
                          presets: OriginPresets.northReasons, field: "north_angle_deg")
            }
            Section {
                ChoiceRow(label: "Outside wall finish", options: ExteriorWallFinish.allCases, title: { $0.label },
                          input: $form.exteriorWallFinish, help: BuildingForm.finishHelp,
                          presets: BuildingForm.finishReasons, field: "exterior_wall_finish")
            }
            Section("Floors in this building") {
                ForEach(FloorID.allCases, id: \.self) { f in
                    Toggle(f.label, isOn: Binding(get: { form.floorIDs.contains(f) }, set: { on in
                        if on { form.floorIDs.append(f) } else { form.floorIDs.removeAll { $0 == f } }
                    }))
                    .frame(minHeight: 44)
                }
                FieldProblem(field: "floor_ids")
            }
            Section {
                DisclosureGroup("Name and directions", isExpanded: $showMore) {
                    TextField("Name", text: $form.name).frame(minHeight: 44)
                    FieldProblem(field: "name")
                    TextField("Corner, in your own words", text: $form.origin, axis: .vertical).frame(minHeight: 44)
                    Picker("x runs", selection: $form.xAxis) { options(OriginPresets.xAxes, form.xAxis) }.frame(minHeight: 44)
                    FieldProblem(field: "x_axis")
                    Picker("y runs", selection: $form.yAxis) { options(OriginPresets.yAxes, form.yAxis) }.frame(minHeight: 44)
                    FieldProblem(field: "y_axis")
                }
            } footer: {
                if showMore { Text("If x runs to the right, y runs to the back. If x runs to the left, y runs to the street.") }
            }
            EvidenceSection(vm: vm, evidence: $form.evidence, checklistItemIDs: ["BLD-1"])
        }
        .onChange(of: problems) { _, now in
            if now.contains(where: { ["name", "x_axis", "y_axis"].contains($0.field) }) { showMore = true }
        }
    }

    private var directions: String {
        form.xAxis.isEmpty || form.yAxis.isEmpty ? "Set the directions under Name and directions."
            : "x runs \(Self.short(form.xAxis)), y runs \(Self.short(form.yAxis))."
    }

    /// "to the right", "to the back", "to the street"; anything else as written.
    static func short(_ axis: String) -> String {
        switch axis {
        case OriginPresets.xAxes[0]: return "to the right"
        case OriginPresets.xAxes[1]: return "to the left"
        case OriginPresets.yAxes[0]: return "to the back"
        case OriginPresets.yAxes[1]: return "to the street"
        default: return axis
        }
    }

    @ViewBuilder private func options(_ presets: [String], _ now: String) -> some View {
        if now.isEmpty { Text("Pick one").tag("") }
        if !now.isEmpty, !presets.contains(now) { Text(now).tag(now) }
        ForEach(presets, id: \.self) { Text(Self.short($0)).tag($0) }
    }
}

struct FloorFormView: View {
    let vm: VisitViewModel
    @State var form: FloorForm
    @State private var problems: [FormProblem] = []
    var body: some View {
        FormSheet(vm: vm, title: form.floor.label, problems: $problems, value: form, media: form.evidence.media,
                  method: $form.evidence.method, deleteID: form.original?.id,
                  cantCheckRest: { form.cantCheckTheRest($0) },
                  onSave: { problems = vm.save(form, itemIDs: ["FL-1"]); return problems.isEmpty }) {
            Section {
                FeetRow(label: "Level", input: $form.levelFt, help: FloorForm.help["level_ft"], field: "level_ft")
                FeetRow(label: "Ceiling height", input: $form.ceilingHeightFt, field: "ceiling_height_ft")
                InchesRow(label: "Floor depth", input: $form.floorDepthIn, help: FloorForm.help["floor_depth_in"],
                          field: "floor_depth_in")
                NumberRow(label: "Roof slope", input: $form.roofSlopeInPerFt, unit: "in per ft",
                          help: FloorForm.help["roof_slope_in_per_ft"], presets: [FloorForm.noRoofAbove],
                          field: "roof_slope_in_per_ft")
            }
            Section {
                FeetRow(label: "Plate height", input: $form.plateHeightFt, help: FloorForm.help["plate_height_ft"],
                        presets: FloorForm.plateReasons, field: "plate_height_ft")
                if form.showsAtticClearHeight {
                    FeetRow(label: "Attic clear height", input: $form.atticClearHeightFt,
                            help: FloorForm.help["attic_clear_height_ft"], presets: FloorForm.atticReasons,
                            field: "attic_clear_height_ft")
                }
            }
            EvidenceSection(vm: vm, evidence: $form.evidence, checklistItemIDs: ["FL-1", "RF-2"])
        }
    }
}

struct WallTypeFormView: View {
    let vm: VisitViewModel
    @State var form: WallTypeForm
    @State private var problems: [FormProblem] = []
    var body: some View {
        FormSheet(vm: vm, title: form.original.map { DisplayNames.wallType($0) } ?? "New wall type", problems: $problems,
                  value: form, media: form.evidence.media, method: $form.evidence.method,
                  deleteID: form.original?.id, cantCheckRest: { form.cantCheckTheRest($0) },
                  onSave: { problems = vm.save(form, itemIDs: ["WT-1"]); return problems.isEmpty }) {
            Section { Text(WallTypeForm.help).font(.callout) }
            Section("Where you measured") {
                WallPicker(vm: vm, label: "Wall", wallID: $form.measuredAtWallID, field: "measured_at_wall_id")
                Picker("At the door or window", selection: $form.measuredAtOpeningID) {
                    Text("None").tag(String?.none)
                    ForEach(vm.draft.floorplan.openings.filter { $0.values.wallID == form.measuredAtWallID }, id: \.id) { o in
                        Text("\(o.values.kind.label), \(o.values.widthFt.map(Units.feetInches) ?? "width not taped") wide")
                            .tag(Optional(o.id))
                    }
                }
                .frame(minHeight: 44)
            }
            Section("Thickness") {
                InchesRow(label: "Total thickness", input: $form.thicknessIn, field: "thickness_in")
                YesNoRow(label: "Includes finishes (drywall, plaster, siding)?", input: $form.includesFinishes,
                         field: "includes_finishes")
            }
            Section("Studs (if visible)") {
                Menu("Fill from a nominal size") {
                    ForEach(["2x3", "2x4", "2x6", "2x8"], id: \.self) { n in Button(n) { form.fillStuds(nominal: n) } }
                }
                .frame(minHeight: 44)
                InchesRow(label: "Stud width", input: $form.studWidthIn, presets: [WallTypeForm.studNotVisible],
                          field: "stud_width_in")
                InchesRow(label: "Stud depth", input: $form.studDepthIn, presets: [WallTypeForm.studNotVisible],
                          field: "stud_depth_in")
                Menu("Fill the usual stud spacing") {
                    ForEach(WallTypeForm.usualSpacings, id: \.self) { s in
                        Button(Units.inchesText(s)) { form.setSpacing(s) }
                    }
                }
                .frame(minHeight: 44)
                InchesRow(label: "Stud spacing", input: $form.studSpacingIn, help: WallTypeForm.spacingHelp,
                          presets: [WallTypeForm.studNotVisible], field: "stud_spacing_in")
            }
            EvidenceSection(vm: vm, evidence: $form.evidence, checklistItemIDs: ["WT-1"], wallID: form.measuredAtWallID)
        }
    }
}

struct WallFormView: View {
    let vm: VisitViewModel
    @State var form: WallForm
    @State private var problems: [FormProblem] = []
    @State private var notConfirmedReason = WallForm.notConfirmedReason
    /// A5: the side (outside/inside) as the engineer sets it. UX-S14: applied only on Save.
    @State private var side: WallSide?

    private var bearingChoice: Binding<Int> {
        Binding(get: {
            switch form.bearing { case .confirmedBearing: return 0; case .confirmedNotBearing: return 1; case .notConfirmed: return 2 }
        }, set: { v in
            form.bearing = v == 0 ? .confirmedBearing : v == 1 ? .confirmedNotBearing : .notConfirmed(reason: notConfirmedReason)
        })
    }

    private func save() -> Bool {
        problems = vm.save(form)
        guard problems.isEmpty else { return false }
        guard let id = form.original?.id, let newSide = side, newSide != form.original?.values.side else { return true }
        problems = vm.runProblems {
            for c in try CapturePlanner.setWallSide(newSide, wallID: id, in: vm.writer.draft, engineerID: vm.engineerID,
                                                    recordedAt: Timestamps.string(Date())) {
                try vm.writer.apply(c)
            }
        }
        return problems.isEmpty
    }

    var body: some View {
        FormSheet(vm: vm, title: form.original.map { vm.wallLabel($0.id) } ?? "Wall", problems: $problems,
                  value: Both(a: form, b: side), media: form.evidence.media, method: $form.evidence.method,
                  onSave: save) {
            Section { Text(WallForm.help).font(.callout) }
            Section("Wall type") {
                ChoiceRow(label: "Type", options: vm.draft.floorplan.wallTypes.map(\.id),
                          title: { DisplayNames.wallType($0, in: vm.draft) },
                          input: $form.wallTypeID, help: "Thickness comes from the type.",
                          presets: ["Not sure which type"], field: "wall_type_id")
                if vm.draft.floorplan.wallTypes.isEmpty {
                    Text("No wall types yet: add one in Wall types first.").font(.callout).foregroundStyle(Brand.warning)
                }
                FeetRow(label: "Height", input: $form.heightFt, field: "height_ft")
            }
            Section("To be removed?") {
                Toggle("This wall is to be removed", isOn: $form.toBeRemoved).frame(minHeight: 44)
                if form.toBeRemoved {
                    Picker("Says so in", selection: $form.removalKind) {
                        Text("Scope of work text").tag(RemovalSource.Kind.scopeText)
                        Text("Plan sheet").tag(RemovalSource.Kind.planSheet)
                    }
                    TextField(form.removalKind == .planSheet ? "Sheet and keynote, e.g. A2.1 keynote 3" : "The scope sentence",
                              text: $form.removalRef, axis: .vertical)
                        .frame(minHeight: 44)
                    FieldProblem(field: "removal_source")
                }
            }
            if form.original != nil {
                Section {
                    Picker("Side", selection: Binding(get: { side ?? form.original?.values.side ?? .exterior },
                                                      set: { side = $0 })) {
                        Text("Outside wall").tag(WallSide.exterior)
                        Text("Inside wall").tag(WallSide.interior)
                    }
                    .pickerStyle(.segmented)
                    .frame(minHeight: 44)
                } header: { Text("Outside or inside") } footer: {
                    Text("Set by the scan. Change it if the scan got it wrong; later scans keep your choice.")
                }
            }
            Section("Bearing (carries load from above)") {
                Picker("Bearing", selection: bearingChoice) {
                    Text("Bearing").tag(0)
                    Text("Not bearing").tag(1)
                    Text("Not confirmed").tag(2)
                }
                .pickerStyle(.segmented)
                .frame(minHeight: 44)
                Text("Pick \"Bearing\" or \"Not bearing\" only if you confirmed it on site.").font(.callout)
                    .foregroundStyle(.secondary)
                if case .notConfirmed = form.bearing {
                    TextField("Why not confirmed?", text: $notConfirmedReason)
                        .frame(minHeight: 44)
                        .onChange(of: notConfirmedReason) { form.bearing = .notConfirmed(reason: notConfirmedReason) }
                }
                FieldProblem(field: "bearing")
            }
            EvidenceSection(vm: vm, evidence: $form.evidence, elementID: form.original?.id, wallID: form.original?.id)
        }
        .onAppear { if case .notConfirmed(let r) = form.bearing { notConfirmedReason = r } }
    }
}

struct OpeningFormView: View {
    let vm: VisitViewModel
    @State var form: OpeningForm
    @State private var problems: [FormProblem] = []
    var body: some View {
        FormSheet(vm: vm, title: form.kind.label, problems: $problems, value: form, media: form.evidence.media,
                  method: $form.evidence.method, deleteID: form.original?.id,
                  cantCheckRest: { form.cantCheckTheRest($0) },
                  onSave: { problems = vm.save(form, itemIDs: ["RM-3"]); return problems.isEmpty }) {
            Section {
                Picker("Kind", selection: $form.kind) {
                    ForEach([OpeningKind.door, .window, .opening], id: \.self) { Text($0.label).tag($0) }
                }
                .frame(minHeight: 44)
                WallPicker(vm: vm, label: "In wall", wallID: $form.wallID, field: "wall_id")
                FeetRow(label: "Offset", input: $form.offsetFt, help: OpeningForm.help["offset_ft"], field: "offset_ft")
                FeetRow(label: "Width", input: $form.widthFt, field: "width_ft")
                FeetRow(label: "Height", input: $form.heightFt, field: "height_ft")
                FeetRow(label: "Sill height", input: $form.sillHeightFt, help: OpeningForm.help["sill_height_ft"],
                        field: "sill_height_ft")
            }
            EvidenceSection(vm: vm, evidence: $form.evidence, checklistItemIDs: ["RM-3"], wallID: form.wallID)
        }
    }
}

struct RoomFormView: View {
    let vm: VisitViewModel
    @State var form: RoomForm
    @State private var problems: [FormProblem] = []
    var body: some View {
        FormSheet(vm: vm, title: form.name.isEmpty ? "Room" : form.name, problems: $problems, value: form,
                  media: form.evidence.media, method: $form.evidence.method,
                  onSave: { problems = vm.save(form, itemIDs: ["RM-2"]); return problems.isEmpty }) {
            Section {
                Picker("Name", selection: $form.name) {
                    if !RoomNames.pickList.contains(form.name) { Text(form.name.isEmpty ? "Pick" : form.name).tag(form.name) }
                    ForEach(RoomNames.pickList, id: \.self) { Text($0).tag($0) }
                }
                .frame(minHeight: 44)
                TextField("Or type a name", text: $form.name).frame(minHeight: 44)
                FieldProblem(field: "name")
                Picker("Floor", selection: $form.floorID) { ForEach(FloorID.allCases, id: \.self) { Text($0.label).tag($0) } }
                    .frame(minHeight: 44)
                FeetRow(label: "Ceiling height", input: $form.ceilingHeightFt, field: "ceiling_height_ft")
            }
            EvidenceSection(vm: vm, evidence: $form.evidence, roomID: form.original?.id, checklistItemIDs: ["RM-2"])
        }
    }
}

struct MemberFormView: View {
    let vm: VisitViewModel
    @State var form: MemberForm
    @State private var problems: [FormProblem] = []

    var itemID: String {
        switch form.type {
        case .joist: return "FR-1"
        case .ceilingJoist, .rafter: return "FR-2"
        default: return "FR-3"
        }
    }

    var body: some View {
        FormSheet(vm: vm, title: form.type.label, problems: $problems, value: form, media: form.evidence.media,
                  method: $form.evidence.method, deleteID: form.original?.id,
                  cantCheckRest: { form.cantCheckTheRest($0) },
                  onSave: { problems = vm.save(form, itemIDs: [itemID]); return problems.isEmpty }) {
            Section {
                Text(form.type.help).font(.callout)
                TextField("Where (e.g. over the kitchen)", text: $form.location).frame(minHeight: 44)
                FieldProblem(field: "location")
                Picker("Room", selection: $form.roomID) {
                    Text("None").tag(String?.none)
                    ForEach(vm.draft.floorplan.rooms, id: \.id) { r in Text(DisplayNames.room(r, in: vm.draft)).tag(Optional(r.id)) }
                }
                .frame(minHeight: 44)
            }
            Section("Size") {
                VStack(alignment: .leading) {
                    TextValueRow(label: "Nominal size (e.g. 2x8)", input: $form.nominal, help: MemberForm.help["nominal"],
                                 field: "nominal")
                    // Seven size buttons don't fit one iPhone row: two rows when needed, each about 44 pt high.
                    ViewThatFits(in: .horizontal) {
                        HStack { nominalButtons(["2x4", "2x6", "2x8", "2x10", "2x12", "4x4", "4x6"]) }
                        VStack(alignment: .leading) {
                            HStack { nominalButtons(["2x4", "2x6", "2x8", "2x10"]) }
                            HStack { nominalButtons(["2x12", "4x4", "4x6"]) }
                        }
                    }
                    .buttonStyle(.bordered).font(.callout)
                }
                InchesRow(label: "Actual width (measured)", input: $form.widthIn, field: "width_in")
                InchesRow(label: "Actual depth (measured)", input: $form.depthIn, field: "depth_in")
                IntRow(label: "Plies (pieces in a built-up member)", input: $form.plies, field: "plies")
            }
            Section("Layout") {
                InchesRow(label: "Spacing", input: $form.spacingIn, help: MemberForm.help["spacing_in"],
                          presets: [MemberForm.singleMember], field: "spacing_in")
                FeetRow(label: "Span", input: $form.spanFt, help: MemberForm.help["span_ft"], field: "span_ft")
                DirectionRow(label: "Which way it runs", input: $form.direction, field: "direction")
            }
            Section {
                Picker("Holds up", selection: $form.use) {
                    Text("Not set").tag(MemberUse?.none)
                    ForEach(MemberUse.allCases, id: \.self) { u in Text(u.label).tag(Optional(u)) }
                }
                .frame(minHeight: 44)
                if form.hasEnds {
                    endPicker("One end rests on", selection: $form.startEnd)
                    endPicker("Other end rests on", selection: $form.endEnd)
                }
            } header: { Text("What it holds up") } footer: {
                Text(form.hasEnds ? "Pick the wall or post under each end. \"Not seen\" if you couldn't see it."
                     : "Roof, ceiling, floor or deck.")
            }
            Section("Grade and condition") {
                TextValueRow(label: "Species and grade (stamp)", input: $form.speciesGrade,
                             help: MemberForm.help["species_grade"], presets: [MemberForm.noStamp], field: "species_grade")
                ChoiceRow(label: "Condition", options: Condition.allCases, title: { $0.label },
                          input: $form.condition, field: "condition")
                TextField("Condition note (rot, cracks, notches)", text: $form.conditionNote, axis: .vertical)
                    .frame(minHeight: 44)
            }
            EvidenceSection(vm: vm, evidence: $form.evidence, roomID: form.roomID, checklistItemIDs: [itemID],
                            elementID: form.original?.id)
        }
    }
}

extension MemberFormView {
    /// What one end of a beam, girder or header bears on (D-PG-9): a wall of its floor, a post, or not seen.
    func endPicker(_ label: String, selection: Binding<EndChoice>) -> some View {
        Picker(label, selection: selection) {
            Text("Not set").tag(EndChoice.notSet)
            Text("Not seen").tag(EndChoice.notSeen)
            ForEach(MemberForm.endOptions(floor: form.floorID, in: vm.draft)) { o in
                Text(o.isWall ? vm.wallLabel(o.id) : "Post \(o.id)").tag(EndChoice.element(o.id))
            }
        }
        .frame(minHeight: 44)
    }

    /// One button per nominal size; about 44 pt high with the bordered padding.
    func nominalButtons(_ sizes: [String]) -> some View {
        ForEach(sizes, id: \.self) { n in
            Button { form.setNominal(n) } label: { Text(n).frame(minWidth: 32, minHeight: 32) }
        }
    }
}

struct FoundationFormView: View {
    let vm: VisitViewModel
    @State var form: FoundationForm
    @State private var problems: [FormProblem] = []
    private let below = [FoundationForm.belowGrade, "No access"]
    var body: some View {
        FormSheet(vm: vm, title: "Foundation", problems: $problems, value: form, media: form.evidence.media,
                  method: $form.evidence.method, deleteID: form.original?.id,
                  cantCheckRest: { form.cantCheckTheRest($0) },
                  onSave: {
                      problems = vm.save(form, itemIDs: FoundationForm.itemIDs(in: vm.draft))
                      return problems.isEmpty
                  }) {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    ValueEntry(label: "Type", cantCheck: $form.type.cantCheck, reason: $form.type.reason,
                               method: $form.type.method) {
                        Picker("Type", selection: Binding(get: { form.type.value }, set: { if let t = $0 { form.setType(t) } })) {
                            Text("Pick one").tag(FoundationType?.none)
                            ForEach(FoundationType.allCases, id: \.self) { Text($0.label).tag(Optional($0)) }
                        }
                        .frame(minHeight: 44)
                    }
                    FieldProblem(field: "type")
                }
                .fieldID("type")
                TextField("Where (e.g. under the north wall)", text: $form.location).frame(minHeight: 44)
                FieldProblem(field: "location")
                MultiWallPicker(vm: vm, label: "Walls above it", wallIDs: $form.wallIDs)
                FieldProblem(field: "wall_ids")
            }
            Section("Footing and stem wall") {
                InchesRow(label: "Footing width", input: $form.footingWidthIn, presets: below, field: "footing_width_in")
                InchesRow(label: "Footing depth", input: $form.footingDepthIn, presets: below, field: "footing_depth_in")
                InchesRow(label: "Stem wall height", input: $form.stemWallHeightIn,
                          help: FoundationForm.help["stem_wall_height_in"], presets: below, field: "stem_wall_height_in")
                InchesRow(label: "Stem wall thickness", input: $form.stemWallThicknessIn, presets: below,
                          field: "stem_wall_thickness_in")
                ChoiceRow(label: "Footing bars", options: FootingBars.allCases, title: { $0.label },
                          input: $form.footingBars, help: FoundationForm.help["footing_bars"],
                          presets: [FoundationForm.barsNotVisible], field: "footing_bars")
            }
            Section("Concrete strength (only from a record)") {
                NumberRow(label: "Concrete strength", input: $form.concreteStrengthPsi, unit: "psi",
                          help: FoundationForm.help["concrete_strength_psi"],
                          presets: [FoundationForm.noConcreteRecord], field: "concrete_strength_psi")
                if !form.concreteStrengthPsi.cantCheck {
                    TextField("Which record (e.g. 1988 drawings, sheet S1)", text: $form.concreteStrengthSource,
                              axis: .vertical)
                        .frame(minHeight: 44)
                    FieldProblem(field: "concrete_strength_source")
                }
            }
            Section("Crawl space and slab") {
                InchesRow(label: "Crawl space height", input: $form.crawlSpaceHeightIn, presets: ["No crawl space"],
                          field: "crawl_space_height_in")
                InchesRow(label: "Cripple wall height (0 if none)", input: $form.crippleWallHeightIn,
                          help: FoundationForm.help["cripple_wall_height_in"], presets: [FoundationForm.noCrawlSpace],
                          field: "cripple_wall_height_in")
                InchesRow(label: "Outside ground above the crawl space", input: $form.exteriorGradeAboveCrawlIn,
                          help: FoundationForm.help["exterior_grade_above_crawl_in"],
                          presets: [FoundationForm.noCrawlSpace, FoundationForm.outsideLower],
                          field: "exterior_grade_above_crawl_in")
                InchesRow(label: "Slab thickness", input: $form.slabThicknessIn, presets: ["No slab", "Slab edge not visible"],
                          field: "slab_thickness_in")
                if form.showsMoistureBarrier {
                    YesNoRow(label: "Moisture barrier visible under the slab?", input: $form.slabMoistureBarrierVisible,
                             help: FoundationForm.help["slab_moisture_barrier_visible"],
                             presets: [FoundationForm.cantTellBarrier, "No slab"], field: "slab_moisture_barrier_visible")
                }
            }
            Section("Sill plate and anchor bolts") {
                InchesRow(label: "Sill plate width", input: $form.sillPlateWidthIn,
                          help: FoundationForm.help["sill_plate_width_in"], field: "sill_plate_width_in")
                InchesRow(label: "Sill plate depth", input: $form.sillPlateDepthIn, field: "sill_plate_depth_in")
                ChoiceRow(label: "Sill plate species (from the stamp)", options: SillSpecies.allCases, title: { $0.label },
                          input: $form.sillSpecies, help: FoundationForm.help["sill_species"],
                          presets: [FoundationForm.noSillStamp], field: "sill_species")
                InchesRow(label: "Anchor bolt diameter", input: $form.anchorBoltDiameterIn, field: "anchor_bolt_diameter_in")
                InchesRow(label: "Anchor bolt spacing", input: $form.anchorBoltSpacingIn, field: "anchor_bolt_spacing_in")
                InchesRow(label: "Anchor bolt edge distance", input: $form.anchorBoltEdgeDistanceIn,
                          help: FoundationForm.help["anchor_bolt_edge_distance_in"], field: "anchor_bolt_edge_distance_in")
            }
            EvidenceSection(vm: vm, evidence: $form.evidence, checklistItemIDs: FoundationForm.itemIDs(in: vm.draft),
                            elementID: form.original?.id)
        }
    }
}

struct SheathingFormView: View {
    let vm: VisitViewModel
    @State var form: SheathingForm
    @State private var problems: [FormProblem] = []
    var body: some View {
        FormSheet(vm: vm, title: "Wall sheathing", problems: $problems, value: form, media: form.evidence.media,
                  method: $form.evidence.method, deleteID: form.original?.id,
                  cantCheckRest: { form.cantCheckTheRest($0) },
                  onSave: { problems = vm.save(form, itemIDs: ["LT-1"]); return problems.isEmpty }) {
            Section {
                Text(SheathingForm.help).font(.callout)
                MultiWallPicker(vm: vm, label: "Walls", wallIDs: $form.wallIDs)
                FieldProblem(field: "wall_ids")
                ChoiceRow(label: "Material", options: SheathingMaterial.allCases, title: { $0.label },
                          input: $form.material, field: "material")
                InchesRow(label: "Thickness", input: $form.thicknessIn, field: "thickness_in")
                TextField("Where you saw it", text: $form.seenAt).frame(minHeight: 44)
                FieldProblem(field: "seen_at")
            }
            EvidenceSection(vm: vm, evidence: $form.evidence, checklistItemIDs: ["LT-1"], elementID: form.original?.id)
        }
    }
}

struct HardwareFormView: View {
    let vm: VisitViewModel
    @State var form: HardwareForm
    @State private var problems: [FormProblem] = []
    var body: some View {
        FormSheet(vm: vm, title: form.kind.label, problems: $problems, value: form, media: form.evidence.media,
                  method: $form.evidence.method, deleteID: form.original?.id,
                  onSave: { problems = vm.save(form, itemIDs: ["LT-2"]); return problems.isEmpty }) {
            Section {
                Text(HardwareForm.help).font(.callout)
                Picker("Kind", selection: $form.kind) { ForEach(HardwareKind.allCases, id: \.self) { Text($0.label).tag($0) } }
                    .frame(minHeight: 44)
                TextValueRow(label: "Stamp (e.g. HDU5)", input: $form.label, presets: [HardwareForm.noStamp], field: "label")
                WallPicker(vm: vm, label: "Wall", wallID: $form.wallID, field: "wall_id")
                TextField("Where", text: $form.location).frame(minHeight: 44)
                FieldProblem(field: "location")
            }
            EvidenceSection(vm: vm, evidence: $form.evidence, checklistItemIDs: ["LT-2"], wallID: form.wallID)
        }
    }
}

struct ChimneyFormView: View {
    let vm: VisitViewModel
    @State var form: ChimneyForm
    @State private var problems: [FormProblem] = []
    var body: some View {
        FormSheet(vm: vm, title: "Chimney", problems: $problems, value: form, media: form.evidence.media,
                  method: $form.evidence.method, deleteID: form.original?.id,
                  cantCheckRest: { form.cantCheckTheRest($0) },
                  onSave: { problems = vm.save(form, itemIDs: ["RF-3"]); return problems.isEmpty }) {
            Section {
                ChoiceRow(label: "Material", options: ChimneyMaterial.allCases, title: { $0.label },
                          input: $form.material, field: "material")
                FeetRow(label: "Width in plan", input: $form.planWidthFt, field: "plan_width_ft")
                FeetRow(label: "Depth in plan", input: $form.planDepthFt, field: "plan_depth_ft")
                FeetRow(label: "Height above the roof", input: $form.heightAboveRoofFt, field: "height_above_roof_ft")
                ChoiceRow(label: "Condition", options: Condition.allCases, title: { $0.label }, input: $form.condition,
                          field: "condition")
                WallPicker(vm: vm, label: "Wall it's on", wallID: $form.wallID, field: "wall_id")
            }
            Section("Where it is and what it does") {
                ChoiceRow(label: "Position", options: ChimneyPosition.allCases, title: { $0.label },
                          input: $form.position, help: ChimneyForm.help["position"], field: "position")
                ChoiceRow(label: "Storeys it passes", options: [1, 2, 3, 4], title: { String($0) },
                          input: $form.stories, help: ChimneyForm.help["stories"], field: "stories")
                YesNoRow(label: "Does the work touch it?", input: $form.affectedByWork,
                         help: ChimneyForm.help["affected_by_work"], presets: ["Scope does not say"],
                         field: "affected_by_work")
            }
            Section {
                ServesChoices(form: $form)
            } header: { Text("What it serves") } footer: { Text(ChimneyForm.help["serves"] ?? "") }
            Section {
                if let b = form.planBuildingID, let floor = ChimneyForm.planFloor(buildingID: b, in: vm.draft) {
                    PlanPointPicker(draft: vm.draft, buildingID: b, floor: floor, point: $form.planPoint)
                        .frame(height: 240)
                    if form.planPoint != nil {
                        Button("Clear the point", role: .destructive) { form.planPoint = nil }.frame(minHeight: 44)
                    }
                } else {
                    Text("No scanned plan yet. The chimney is placed by the wall it's on.").font(.callout)
                }
            } header: { Text("Where it is on the plan") } footer: { Text("Tap the plan where the chimney stands.") }
            Section("Steel and footing") {
                YesNoRow(label: "Reinforced (steel bars inside)?", input: $form.reinforced,
                         help: ChimneyForm.help["reinforced"], presets: [ChimneyForm.reinforcingHidden],
                         field: "reinforced")
                YesNoRow(label: "Anchored to the roof or floors?", input: $form.anchored,
                         help: ChimneyForm.help["anchored"], presets: [ChimneyForm.noAtticAccess], field: "anchored")
                InchesRow(label: "Footing width", input: $form.footingWidthIn, help: ChimneyForm.help["footing_width_in"],
                          presets: [ChimneyForm.footingHidden], field: "footing_width_in")
                InchesRow(label: "Footing length", input: $form.footingLengthIn, presets: [ChimneyForm.footingHidden],
                          field: "footing_length_in")
                InchesRow(label: "Footing depth", input: $form.footingDepthIn, presets: [ChimneyForm.footingHidden],
                          field: "footing_depth_in")
            }
            EvidenceSection(vm: vm, evidence: $form.evidence, checklistItemIDs: ["RF-3"], wallID: form.wallID)
        }
    }
}

struct RoofingFormView: View {
    let vm: VisitViewModel
    @State var form: RoofingForm
    @State private var problems: [FormProblem] = []
    var body: some View {
        FormSheet(vm: vm, title: "Roofing", problems: $problems, value: form, media: form.evidence.media,
                  method: $form.evidence.method, deleteID: form.original?.id,
                  cantCheckRest: { form.cantCheckTheRest($0) },
                  onSave: { problems = vm.save(form, itemIDs: ["RF-1"]); return problems.isEmpty }) {
            Section {
                Text(RoofingForm.help).font(.callout)
                ChoiceRow(label: "Roof covering", options: RoofingMaterial.allCases, title: { $0.label },
                          input: $form.material, field: "material")
                IntRow(label: "Layers", input: $form.layers, field: "layers")
                ChoiceRow(label: "Roof sheathing", options: form.sheathingChoices, title: { $0.label },
                          input: $form.roofSheathing, help: RoofingForm.sheathingHelp,
                          presets: RoofingForm.sheathingReasons, field: "roof_sheathing")
            }
            EvidenceSection(vm: vm, evidence: $form.evidence, checklistItemIDs: ["RF-1"], elementID: form.original?.id)
        }
    }
}

/// Round 3 (REM-4): what exists today under a place where the plans put a new post.
struct PostSupportFormView: View {
    let vm: VisitViewModel
    @State var form: PostSupportForm
    @State private var problems: [FormProblem] = []
    var body: some View {
        FormSheet(vm: vm, title: "Under a new post", problems: $problems, value: form, media: form.evidence.media,
                  method: $form.evidence.method, deleteID: form.original?.id,
                  cantCheckRest: { form.cantCheckTheRest($0) },
                  onSave: { problems = vm.save(form, itemIDs: [PostSupportForm.itemID]); return problems.isEmpty }) {
            Section {
                Text(PostSupportForm.help).font(.callout)
                TextField("Where (e.g. north end of the kitchen wall)", text: $form.location, axis: .vertical)
                    .frame(minHeight: 44)
                FieldProblem(field: "location")
                WallPicker(vm: vm, label: "Wall being removed", wallID: $form.wallID, field: "wall_id")
            }
            Section("What is under it today") {
                VStack(alignment: .leading, spacing: 6) {
                    ValueEntry(label: "What is under it", cantCheck: $form.supportKind.cantCheck,
                               reason: $form.supportKind.reason, method: $form.supportKind.method,
                               presets: [PostSupportForm.cantSee]) {
                        Picker("What is under it", selection: Binding(get: { form.supportKind.value },
                                                                       set: { if let k = $0 { form.setKind(k) } })) {
                            Text("Pick one").tag(PostSupportKind?.none)
                            ForEach(PostSupportKind.allCases, id: \.self) { Text($0.label).tag(Optional($0)) }
                        }
                        .frame(minHeight: 44)
                    }
                    FieldProblem(field: "support_kind")
                    if let k = form.supportKind.value { HelpText(text: k.help) }
                }
                .fieldID("support_kind")
            }
            if form.showsFootingSize {
                Section("Footing size (if you can see it)") {
                    InchesRow(label: "Footing width", input: $form.footingWidthIn, presets: [PostSupportForm.footingHidden],
                              field: "footing_width_in")
                    InchesRow(label: "Footing length", input: $form.footingLengthIn, presets: [PostSupportForm.footingHidden],
                              field: "footing_length_in")
                    InchesRow(label: "Footing depth", input: $form.footingDepthIn, presets: [PostSupportForm.footingHidden],
                              field: "footing_depth_in")
                }
            }
            EvidenceSection(vm: vm, evidence: $form.evidence, checklistItemIDs: [PostSupportForm.itemID],
                            elementID: form.original?.id, wallID: form.wallID)
        }
    }
}

struct GroundSlopeFormView: View {
    let vm: VisitViewModel
    @State var form: GroundSlopeForm
    @State private var problems: [FormProblem] = []
    var body: some View {
        FormSheet(vm: vm, title: "Ground slope", problems: $problems, value: form, media: form.evidence.media,
                  method: $form.evidence.method, deleteID: form.original?.id,
                  cantCheckRest: { form.cantCheckTheRest($0) },
                  onSave: { problems = vm.save(form, itemIDs: ["ST-1"]); return problems.isEmpty }) {
            Section {
                Text(GroundSlopeForm.help).font(.callout)
                WallPicker(vm: vm, label: "Next to wall", wallID: $form.nearWallID, field: "near_wall_id")
                if form.noWallReason != nil { Text(SiteWall.noScanHelp).font(.callout).foregroundStyle(Color.secondary) }
                DirectionRow(label: "Downhill direction", input: $form.direction, field: "direction")
                FeetRow(label: "Drop", input: $form.dropFt, field: "drop_ft")
                FeetRow(label: "Over a taped distance of", input: $form.overDistanceFt, field: "over_distance_ft")
            }
            EvidenceSection(vm: vm, evidence: $form.evidence, checklistItemIDs: ["ST-1"], wallID: form.nearWallID)
        }
    }
}

struct PropertyLineFormView: View {
    let vm: VisitViewModel
    @State var form: PropertyLineForm
    @State private var problems: [FormProblem] = []
    var body: some View {
        FormSheet(vm: vm, title: "Property line, \(form.side.label.lowercased())", problems: $problems, value: form,
                  media: form.evidence.media, method: $form.evidence.method, deleteID: form.original?.id,
                  onSave: { problems = vm.save(form, itemIDs: ["ST-2"]); return problems.isEmpty }) {
            Section {
                Text(PropertyLineForm.help).font(.callout)
                Picker("Side", selection: $form.side) { ForEach(PropertyLineSide.allCases, id: \.self) { Text($0.label).tag($0) } }
                    .frame(minHeight: 44)
                WallPicker(vm: vm, label: "Taped from wall", wallID: $form.fromWallID, field: "from_wall_id")
                if form.noWallReason != nil { Text(SiteWall.noScanHelp).font(.callout).foregroundStyle(Color.secondary) }
                FeetRow(label: "Distance to the line", input: $form.distanceFt, field: "distance_ft")
                Picker("How you know where the line is", selection: $form.identifiedBy) {
                    Text("Pick one").tag(LineIdentifiedBy?.none)
                    ForEach(LineIdentifiedBy.allCases, id: \.self) { Text($0.label).tag(Optional($0)) }
                }
                .frame(minHeight: 44)
                FieldProblem(field: "identified_by")
                TextField("Note (e.g. which marker)", text: $form.identifiedNote, axis: .vertical).frame(minHeight: 44)
                FieldProblem(field: "identified_note")
            }
            EvidenceSection(vm: vm, evidence: $form.evidence, checklistItemIDs: ["ST-2"], wallID: form.fromWallID)
        }
    }
}

struct NearbyFormView: View {
    let vm: VisitViewModel
    @State var form: NearbyStructureForm
    @State private var problems: [FormProblem] = []
    var body: some View {
        FormSheet(vm: vm, title: "Nearby structure", problems: $problems, value: form, media: form.evidence.media,
                  method: $form.evidence.method, deleteID: form.original?.id,
                  onSave: { problems = vm.save(form, itemIDs: ["ST-3"]); return problems.isEmpty }) {
            Section {
                Text(NearbyStructureForm.help).font(.callout)
                Picker("What", selection: $form.kind) {
                    Text("Pick").tag("")
                    ForEach(NearbyStructureForm.kinds, id: \.self) { Text($0).tag($0) }
                }
                .frame(minHeight: 44)
                FieldProblem(field: "kind")
                TextField("Description", text: $form.description).frame(minHeight: 44)
                WallPicker(vm: vm, label: "Taped from wall", wallID: $form.fromWallID, field: "from_wall_id")
                if form.noWallReason != nil { Text(SiteWall.noScanHelp).font(.callout).foregroundStyle(Color.secondary) }
                FeetRow(label: "Distance", input: $form.distanceFt, field: "distance_ft")
            }
            EvidenceSection(vm: vm, evidence: $form.evidence, checklistItemIDs: ["ST-3"], wallID: form.fromWallID)
        }
    }
}

struct UtilityFormView: View {
    let vm: VisitViewModel
    @State var form: UtilityForm
    @State private var problems: [FormProblem] = []
    var body: some View {
        FormSheet(vm: vm, title: form.kind.label, problems: $problems, value: form, media: form.evidence.media,
                  method: $form.evidence.method, deleteID: form.original?.id,
                  onSave: { problems = vm.save(form, itemIDs: [form.kind.checklistItemID]); return problems.isEmpty }) {
            Section {
                Text(form.kind.help).font(.callout)
                WallValueRow(vm: vm, label: "Wall it's on", input: $form.wallID, field: "wall_id")
            }
            EvidenceSection(vm: vm, evidence: $form.evidence, checklistItemIDs: [form.kind.checklistItemID],
                            wallID: form.wallID.value)
        }
    }
}

struct MeasurementFormView: View {
    let vm: VisitViewModel
    @State var form: MeasurementForm
    @State private var problems: [FormProblem] = []
    var body: some View {
        FormSheet(vm: vm, title: form.kind == .tapeCheck ? "Tape check" : form.kind.label, problems: $problems,
                  value: form, media: form.evidence.media, method: $form.evidence.method,
                  deleteID: form.original?.id,
                  onSave: { problems = vm.saveMeasurement(form); return problems.isEmpty }) {
            if form.kind == .tapeCheck, !cornerOptions.isEmpty {
                Section {
                    cornerPicker("From corner", isFrom: true)
                    cornerPicker("To corner", isFrom: false)
                } header: { Text("Corners on the plan") } footer: {
                    Text("Pick where the tape started and ended: an outside corner, or the end of a wall.")
                }
            }
            Section {
                if form.kind == .tapeCheck { Text(MeasurementForm.help).font(.callout) }
                TextField("From (e.g. outside face, front-left corner)", text: $form.from, axis: .vertical)
                    .frame(minHeight: 44)
                FieldProblem(field: "from")
                TextField("To", text: $form.to, axis: .vertical).frame(minHeight: 44)
                FieldProblem(field: "to")
                FeetRow(label: "Taped length", input: $form.lengthFt, field: "length_ft")
                Picker("Along wall", selection: Binding(get: { form.wallID }, set: { id in
                    if let id, let w = vm.draft.floorplan.walls.first(where: { $0.id == id }), form.kind == .tapeCheck {
                        form.usePlanLength(of: w)
                    } else { form.wallID = id }
                })) {
                    Text("None").tag(String?.none)
                    ForEach(WallBulk.groups(vm.draft)) { g in
                        Section(g.title) {
                            ForEach(g.wallIDs, id: \.self) { id in Text(vm.wallLabel(id)).tag(Optional(id)) }
                        }
                    }
                }
                .frame(minHeight: 44)
                FieldProblem(field: "wall_id")
            }
            if form.kind == .tapeCheck {
                Section("Same distance on the scanned plan") {
                    FeetRow(label: "Plan length", input: $form.planLengthFt, presets: [MeasurementForm.noPlan],
                            field: "plan_length_ft")
                    if let d = form.differenceIn { Text("Tape minus plan: \(Units.inchesText(d))") }
                    if let w = form.scaleWarning { Text(w).foregroundStyle(Brand.warning) }
                }
            }
            EvidenceSection(vm: vm, evidence: $form.evidence, checklistItemIDs: form.kind == .tapeCheck ? ["BLD-3"] : [],
                            wallID: form.wallID)
        }
    }
}

extension MeasurementFormView {
    /// D-PG-9: the corners a tape check can start or end at (outside corners by compass, then wall ends).
    var cornerOptions: [CornerOption] { TapeCornerOptions.options(buildingID: form.buildingID, in: vm.draft) }

    func cornerPicker(_ label: String, isFrom: Bool) -> some View {
        let options = cornerOptions
        return Picker(label, selection: Binding<String?>(
            get: { isFrom ? form.fromCorner : form.toCorner },
            set: { id in form.pickCorner(options.first { $0.id == id }, from: isFrom) })) {
            Text("Not set").tag(String?.none)
            ForEach(options) { o in Text(o.label).tag(Optional(o.id)) }
        }
        .frame(minHeight: 44)
    }
}

struct YardFormView: View {
    let vm: VisitViewModel
    @State var form: YardForm
    @State private var problems: [FormProblem] = []
    var body: some View {
        FormSheet(vm: vm, title: "Yard", problems: $problems, value: form, media: form.photos,
                  onSave: { problems = vm.runProblems { try vm.saver.saveYard(form) }; return problems.isEmpty }) {
            Section {
                TakePhotoButton(vm: vm, title: "Take a yard photo", checklistItemIDs: ["ST-4"]) { ids in
                    form.photos.append(contentsOf: ids.filter { !form.photos.contains($0) })
                }
                MediaStrip(vm: vm, photoIDs: form.photos) { removed in form.photos.removeAll { $0 == removed } }
                FieldProblem(field: "photos")
                TextField("Note (slope, trees, access for equipment)", text: $form.note, axis: .vertical)
                    .frame(minHeight: 44)
            }
        }
    }
}
