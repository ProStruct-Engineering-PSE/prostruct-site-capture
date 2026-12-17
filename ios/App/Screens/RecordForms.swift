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

struct FormRouter: View {
    let vm: VisitViewModel
    let target: EditTarget

    var body: some View {
        switch target {
        case .building(let r): BuildingFormView(vm: vm, form: r.map(BuildingForm.init(editing:)) ?? BuildingForm())
        case .floor(let f, let b, let r):
            FloorFormView(vm: vm, form: r.map(FloorForm.init(editing:)) ?? FloorForm(floor: f, buildingID: b))
        case .wallType(let r):
            WallTypeFormView(vm: vm, form: r.map(WallTypeForm.init(editing:)) ?? WallTypeForm(lastUsed: vm.lastUsed))
        case .wall(let r): WallFormView(vm: vm, form: WallForm(editing: r, wallTypes: vm.draft.floorplan.wallTypes))
        case .opening(let k, let w, let r):
            OpeningFormView(vm: vm, form: r.map(OpeningForm.init(editing:)) ?? OpeningForm(kind: k, wallID: w))
        case .room(let r): RoomFormView(vm: vm, form: RoomForm(editing: r))
        case .member(let t, let f, let r):
            MemberFormView(vm: vm, form: r.map(MemberForm.init(editing:)) ?? MemberForm(type: t, floorID: f, lastUsed: vm.lastUsed))
        case .foundation(let r): FoundationFormView(vm: vm, form: r.map(FoundationForm.init(editing:)) ?? FoundationForm())
        case .sheathing(let r): SheathingFormView(vm: vm, form: r.map(SheathingForm.init(editing:)) ?? SheathingForm())
        case .hardware(let k, let r): HardwareFormView(vm: vm, form: r.map(HardwareForm.init(editing:)) ?? HardwareForm(kind: k))
        case .chimney(let r): ChimneyFormView(vm: vm, form: r.map(ChimneyForm.init(editing:)) ?? ChimneyForm())
        case .roofing(let r):
            RoofingFormView(vm: vm, form: r.map(RoofingForm.init(editing:)) ?? RoofingForm(buildingID: vm.buildingID))
        case .groundSlope(let r):
            GroundSlopeFormView(vm: vm, form: r.map(GroundSlopeForm.init(editing:)) ?? GroundSlopeForm(buildingID: vm.buildingID))
        case .propertyLine(let s, let r):
            PropertyLineFormView(vm: vm, form: r.map(PropertyLineForm.init(editing:)) ?? PropertyLineForm(side: s))
        case .nearby(let r): NearbyFormView(vm: vm, form: r.map(NearbyStructureForm.init(editing:)) ?? NearbyStructureForm())
        case .utility(let k, let r): UtilityFormView(vm: vm, form: r.map(UtilityForm.init(editing:)) ?? UtilityForm(kind: k))
        case .measurement(let k, let r):
            MeasurementFormView(vm: vm, form: r.map(MeasurementForm.init(editing:))
                                ?? MeasurementForm(kind: k, buildingID: k == .tapeCheck ? vm.buildingID : nil))
        case .yard: YardFormView(vm: vm, form: YardForm(vm.draft.site.yard))
        case .question(let key):
            if let q = vm.draft.questions?.siteVisitQuestions.first(where: { $0.key == key }) {
                QuestionFormView(vm: vm, model: QuestionFormModel(question: q,
                                                                 existing: vm.draft.answers.first { $0.key == key }))
            }
        }
    }
}

struct BuildingFormView: View {
    let vm: VisitViewModel
    @State var form: BuildingForm
    @State private var problems: [String] = []
    var body: some View {
        FormSheet(title: "Building setup", readOnly: vm.isSealed, problems: $problems,
                  onSave: { problems = vm.save(form, itemIDs: ["BLD-1"]); return problems.isEmpty }) {
            Section { Text(BuildingForm.help).font(.caption) }
            Section("Building") { TextField("Name", text: $form.name) }
            Section("Origin (0, 0)") {
                TextField("Where the origin is", text: $form.origin, axis: .vertical)
                Menu("Pick a corner") { ForEach(OriginPresets.corners, id: \.self) { c in Button(c) { form.origin = c } } }
            }
            Section("x direction") {
                TextField("Which way x runs", text: $form.xAxis, axis: .vertical)
                Menu("Pick") { ForEach(OriginPresets.xAxes, id: \.self) { c in Button(c) { form.xAxis = c } } }
            }
            Section("y direction") {
                TextField("Which way y runs", text: $form.yAxis, axis: .vertical)
                Menu("Pick") { ForEach(OriginPresets.yAxes, id: \.self) { c in Button(c) { form.yAxis = c } } }
            }
            Section("North") {
                NumberRow(label: "North angle", input: $form.northAngleDeg, unit: "°",
                          help: "Angle from the x direction to true north, counter-clockwise (compass).",
                          presets: OriginPresets.northReasons)
            }
            Section("Floors in this building") {
                ForEach(FloorID.allCases, id: \.self) { f in
                    Toggle(f.label, isOn: Binding(get: { form.floorIDs.contains(f) }, set: { on in
                        if on { form.floorIDs.append(f) } else { form.floorIDs.removeAll { $0 == f } }
                    }))
                }
            }
            EvidenceSection(vm: vm, evidence: $form.evidence, checklistItemIDs: ["BLD-1"])
        }
    }
}

struct FloorFormView: View {
    let vm: VisitViewModel
    @State var form: FloorForm
    @State private var problems: [String] = []
    var body: some View {
        FormSheet(title: form.floor.label, readOnly: vm.isSealed, problems: $problems,
                  onSave: { problems = vm.save(form, itemIDs: ["FL-1"]); return problems.isEmpty }) {
            Section {
                FeetRow(label: "Level", input: $form.levelFt, help: FloorForm.help["level_ft"])
                FeetRow(label: "Ceiling height", input: $form.ceilingHeightFt)
                InchesRow(label: "Floor depth", input: $form.floorDepthIn, help: FloorForm.help["floor_depth_in"])
                NumberRow(label: "Roof slope", input: $form.roofSlopeInPerFt, unit: "in per ft",
                          help: FloorForm.help["roof_slope_in_per_ft"], presets: [FloorForm.noRoofAbove])
            }
            EvidenceSection(vm: vm, evidence: $form.evidence, checklistItemIDs: ["FL-1", "RF-2"])
        }
    }
}

struct WallTypeFormView: View {
    let vm: VisitViewModel
    @State var form: WallTypeForm
    @State private var problems: [String] = []
    var body: some View {
        FormSheet(title: "Wall type", readOnly: vm.isSealed, problems: $problems,
                  onSave: { problems = vm.save(form, itemIDs: ["WT-1"]); return problems.isEmpty }) {
            Section { Text(WallTypeForm.help).font(.caption) }
            Section("Where you measured") {
                WallPicker(vm: vm, label: "Wall", wallID: $form.measuredAtWallID)
                Picker("Opening", selection: $form.measuredAtOpeningID) {
                    Text("None").tag(String?.none)
                    ForEach(vm.draft.floorplan.openings.filter { $0.values.wallID == form.measuredAtWallID }, id: \.id) { o in
                        Text("\(o.id) \(o.values.kind.rawValue)").tag(Optional(o.id))
                    }
                }
            }
            Section("Thickness") {
                InchesRow(label: "Total thickness", input: $form.thicknessIn)
                YesNoRow(label: "Includes finishes (drywall, plaster, siding)?", input: $form.includesFinishes)
            }
            Section("Studs (if visible)") {
                Menu("Fill from a nominal size") {
                    ForEach(["2x3", "2x4", "2x6", "2x8"], id: \.self) { n in Button(n) { form.fillStuds(nominal: n) } }
                }
                InchesRow(label: "Stud width", input: $form.studWidthIn, presets: [WallTypeForm.studNotVisible])
                InchesRow(label: "Stud depth", input: $form.studDepthIn, presets: [WallTypeForm.studNotVisible])
            }
            EvidenceSection(vm: vm, evidence: $form.evidence, checklistItemIDs: ["WT-1"], wallID: form.measuredAtWallID)
        }
    }
}

struct WallFormView: View {
    let vm: VisitViewModel
    @State var form: WallForm
    @State private var problems: [String] = []
    @State private var notConfirmedReason = WallForm.notConfirmedReason
    /// A5: the side (exterior/interior) as the engineer sets it. Kept by later scan merges.
    @State private var side: WallSide?

    private var bearingChoice: Binding<Int> {
        Binding(get: {
            switch form.bearing { case .confirmedBearing: return 0; case .confirmedNotBearing: return 1; case .notConfirmed: return 2 }
        }, set: { v in
            form.bearing = v == 0 ? .confirmedBearing : v == 1 ? .confirmedNotBearing : .notConfirmed(reason: notConfirmedReason)
        })
    }

    var body: some View {
        FormSheet(title: form.original.map { vm.wallLabel($0.id) } ?? "Wall", readOnly: vm.isSealed, problems: $problems,
                  onSave: { problems = vm.save(form); return problems.isEmpty }) {
            Section { Text(WallForm.help).font(.caption) }
            Section("Wall type") {
                ChoiceRow(label: "Type", options: vm.draft.floorplan.wallTypes.map(\.id), title: { id in
                    let t = vm.draft.floorplan.wallTypes.first { $0.id == id }
                    return "\(id) \(t?.values.thicknessIn.map(Units.inchesText) ?? "")"
                }, input: $form.wallTypeID, help: "Thickness comes from the type.", presets: ["Not sure which type"])
                FeetRow(label: "Height", input: $form.heightFt)
            }
            Section("To be removed?") {
                Toggle("This wall is to be removed", isOn: $form.toBeRemoved)
                if form.toBeRemoved {
                    Picker("Says so in", selection: $form.removalKind) {
                        Text("Scope of work text").tag(RemovalSource.Kind.scopeText)
                        Text("Plan sheet").tag(RemovalSource.Kind.planSheet)
                    }
                    TextField(form.removalKind == .planSheet ? "Sheet and keynote, e.g. A2.1 keynote 3" : "The scope sentence",
                              text: $form.removalRef, axis: .vertical)
                }
            }
            if let id = form.original?.id {
                Section {
                    Picker("Side", selection: Binding(get: { side ?? form.original?.values.side ?? .exterior },
                                                      set: { newSide in
                        side = newSide
                        let errors = vm.run {
                            for c in try CapturePlanner.setWallSide(newSide, wallID: id, in: vm.writer.draft,
                                                                    engineerID: vm.engineerID,
                                                                    recordedAt: Timestamps.string(Date())) {
                                try vm.writer.apply(c)
                            }
                        }
                        if let e = errors.first { vm.errorMessage = e }
                    })) {
                        Text("Exterior").tag(WallSide.exterior)
                        Text("Interior").tag(WallSide.interior)
                    }
                    .pickerStyle(.segmented)
                } header: { Text("Side") } footer: {
                    Text("Set by the scan. Change it if the scan got it wrong; later scans keep your choice.")
                }
            }
            Section("Bearing (carries load from above)") {
                Picker("Bearing", selection: bearingChoice) {
                    Text("Confirmed bearing").tag(0)
                    Text("Confirmed not bearing").tag(1)
                    Text("Not confirmed").tag(2)
                }
                .pickerStyle(.segmented)
                if case .notConfirmed = form.bearing {
                    TextField("Why not confirmed?", text: $notConfirmedReason)
                        .onChange(of: notConfirmedReason) { form.bearing = .notConfirmed(reason: notConfirmedReason) }
                }
            }
            EvidenceSection(vm: vm, evidence: $form.evidence, elementID: form.original?.id, wallID: form.original?.id)
        }
        .onAppear { if case .notConfirmed(let r) = form.bearing { notConfirmedReason = r } }
    }
}

struct OpeningFormView: View {
    let vm: VisitViewModel
    @State var form: OpeningForm
    @State private var problems: [String] = []
    var body: some View {
        FormSheet(title: form.kind.rawValue.capitalized, readOnly: vm.isSealed, problems: $problems,
                  onSave: { problems = vm.save(form, itemIDs: ["RM-3"]); return problems.isEmpty }) {
            Section {
                Picker("Kind", selection: $form.kind) {
                    Text("Door").tag(OpeningKind.door); Text("Window").tag(OpeningKind.window)
                    Text("Opening").tag(OpeningKind.opening)
                }
                WallPicker(vm: vm, label: "In wall", wallID: $form.wallID)
                FeetRow(label: "Offset", input: $form.offsetFt, help: OpeningForm.help["offset_ft"])
                FeetRow(label: "Width", input: $form.widthFt)
                FeetRow(label: "Height", input: $form.heightFt)
                FeetRow(label: "Sill height", input: $form.sillHeightFt, help: OpeningForm.help["sill_height_ft"])
            }
            EvidenceSection(vm: vm, evidence: $form.evidence, checklistItemIDs: ["RM-3"], wallID: form.wallID)
        }
    }
}

struct RoomFormView: View {
    let vm: VisitViewModel
    @State var form: RoomForm
    @State private var problems: [String] = []
    var body: some View {
        FormSheet(title: "Room", readOnly: vm.isSealed, problems: $problems,
                  onSave: { problems = vm.save(form, itemIDs: ["RM-2"]); return problems.isEmpty }) {
            Section {
                Picker("Name", selection: $form.name) {
                    if !RoomNames.pickList.contains(form.name) { Text(form.name.isEmpty ? "Pick" : form.name).tag(form.name) }
                    ForEach(RoomNames.pickList, id: \.self) { Text($0).tag($0) }
                }
                TextField("Or type a name", text: $form.name)
                Picker("Floor", selection: $form.floorID) { ForEach(FloorID.allCases, id: \.self) { Text($0.label).tag($0) } }
                FeetRow(label: "Ceiling height", input: $form.ceilingHeightFt)
            }
            EvidenceSection(vm: vm, evidence: $form.evidence, roomID: form.original?.id, checklistItemIDs: ["RM-2"])
        }
    }
}

struct MemberFormView: View {
    let vm: VisitViewModel
    @State var form: MemberForm
    @State private var problems: [String] = []

    var itemID: String {
        switch form.type {
        case .joist: return "FR-1"
        case .ceilingJoist, .rafter: return "FR-2"
        default: return "FR-3"
        }
    }

    var body: some View {
        FormSheet(title: form.type.label, readOnly: vm.isSealed, problems: $problems,
                  onSave: { problems = vm.save(form, itemIDs: [itemID]); return problems.isEmpty }) {
            Section {
                Text(form.type.help).font(.caption)
                TextField("Where (e.g. over the kitchen)", text: $form.location)
                Picker("Room", selection: $form.roomID) {
                    Text("None").tag(String?.none)
                    ForEach(vm.draft.floorplan.rooms, id: \.id) { r in Text("\(r.id) \(r.values.name)").tag(Optional(r.id)) }
                }
            }
            Section("Size") {
                VStack(alignment: .leading) {
                    TextValueRow(label: "Nominal size (e.g. 2x8)", input: $form.nominal, help: MemberForm.help["nominal"])
                    // B7: seven size buttons don't fit one iPhone row: two rows when needed, each about 44 pt high.
                    ViewThatFits(in: .horizontal) {
                        HStack { nominalButtons(["2x4", "2x6", "2x8", "2x10", "2x12", "4x4", "4x6"]) }
                        VStack(alignment: .leading) {
                            HStack { nominalButtons(["2x4", "2x6", "2x8", "2x10"]) }
                            HStack { nominalButtons(["2x12", "4x4", "4x6"]) }
                        }
                    }
                    .buttonStyle(.bordered).font(.callout)
                }
                InchesRow(label: "Actual width (measured)", input: $form.widthIn)
                InchesRow(label: "Actual depth (measured)", input: $form.depthIn)
                IntRow(label: "Plies (pieces in a built-up member)", input: $form.plies)
            }
            Section("Layout") {
                InchesRow(label: "Spacing", input: $form.spacingIn, help: MemberForm.help["spacing_in"],
                          presets: [MemberForm.singleMember])
                FeetRow(label: "Span", input: $form.spanFt, help: MemberForm.help["span_ft"])
                DirectionRow(label: "Direction", input: $form.direction, help: MemberForm.help["direction"])
            }
            Section("Grade and condition") {
                TextValueRow(label: "Species and grade (stamp)", input: $form.speciesGrade,
                             help: MemberForm.help["species_grade"], presets: [MemberForm.noStamp])
                ChoiceRow(label: "Condition", options: Condition.allCases, title: { $0.rawValue.capitalized },
                          input: $form.condition)
                TextField("Condition note (rot, cracks, notches)", text: $form.conditionNote, axis: .vertical)
            }
            EvidenceSection(vm: vm, evidence: $form.evidence, roomID: form.roomID, checklistItemIDs: [itemID],
                            elementID: form.original?.id)
        }
    }
}

extension MemberFormView {
    /// One button per nominal size; the label is about 44 pt high with the bordered padding.
    func nominalButtons(_ sizes: [String]) -> some View {
        ForEach(sizes, id: \.self) { n in
            Button { form.setNominal(n) } label: { Text(n).frame(minWidth: 30, minHeight: 30) }
        }
    }
}

struct FoundationFormView: View {
    let vm: VisitViewModel
    @State var form: FoundationForm
    @State private var problems: [String] = []
    private let below = [FoundationForm.belowGrade, "No access"]
    var body: some View {
        FormSheet(title: "Foundation", readOnly: vm.isSealed, problems: $problems,
                  onSave: { problems = vm.save(form, itemIDs: ["FN-1", "FN-2", "FN-3"]); return problems.isEmpty }) {
            Section {
                Picker("Type", selection: Binding(get: { form.type.value }, set: { if let t = $0 { form.setType(t) } })) {
                    Text("Pick one").tag(FoundationType?.none)
                    ForEach(FoundationType.allCases, id: \.self) { Text($0.label).tag(Optional($0)) }
                }
                CantCheckControls(cantCheck: $form.type.cantCheck, reason: $form.type.reason, method: $form.type.method)
                TextField("Where (e.g. under the north wall)", text: $form.location)
                MultiWallPicker(vm: vm, label: "Walls above it", wallIDs: $form.wallIDs)
            }
            Section("Footing and stem wall") {
                InchesRow(label: "Footing width", input: $form.footingWidthIn, presets: below)
                InchesRow(label: "Footing depth", input: $form.footingDepthIn, presets: below)
                InchesRow(label: "Stem wall height", input: $form.stemWallHeightIn, help: FoundationForm.help["stem_wall_height_in"], presets: below)
                InchesRow(label: "Stem wall thickness", input: $form.stemWallThicknessIn, presets: below)
            }
            Section("Crawl space and slab") {
                InchesRow(label: "Crawl space height", input: $form.crawlSpaceHeightIn, presets: ["No crawl space"])
                InchesRow(label: "Slab thickness", input: $form.slabThicknessIn, presets: ["No slab", "Slab edge not visible"])
            }
            Section("Sill plate and anchor bolts") {
                InchesRow(label: "Sill plate width", input: $form.sillPlateWidthIn, help: FoundationForm.help["sill_plate_width_in"])
                InchesRow(label: "Sill plate depth", input: $form.sillPlateDepthIn)
                InchesRow(label: "Anchor bolt diameter", input: $form.anchorBoltDiameterIn)
                InchesRow(label: "Anchor bolt spacing", input: $form.anchorBoltSpacingIn)
                InchesRow(label: "Anchor bolt edge distance", input: $form.anchorBoltEdgeDistanceIn,
                          help: FoundationForm.help["anchor_bolt_edge_distance_in"])
            }
            EvidenceSection(vm: vm, evidence: $form.evidence, checklistItemIDs: ["FN-1", "FN-2", "FN-3"],
                            elementID: form.original?.id)
        }
    }
}

struct SheathingFormView: View {
    let vm: VisitViewModel
    @State var form: SheathingForm
    @State private var problems: [String] = []
    var body: some View {
        FormSheet(title: "Wall sheathing", readOnly: vm.isSealed, problems: $problems,
                  onSave: { problems = vm.save(form, itemIDs: ["LT-1"]); return problems.isEmpty }) {
            Section {
                Text(SheathingForm.help).font(.caption)
                MultiWallPicker(vm: vm, label: "Walls", wallIDs: $form.wallIDs)
                ChoiceRow(label: "Material", options: SheathingMaterial.allCases,
                          title: { $0.rawValue.replacingOccurrences(of: "_", with: " ") }, input: $form.material)
                InchesRow(label: "Thickness", input: $form.thicknessIn)
                TextField("Where you saw it", text: $form.seenAt)
            }
            EvidenceSection(vm: vm, evidence: $form.evidence, checklistItemIDs: ["LT-1"], elementID: form.original?.id)
        }
    }
}

struct HardwareFormView: View {
    let vm: VisitViewModel
    @State var form: HardwareForm
    @State private var problems: [String] = []
    var body: some View {
        FormSheet(title: "Hardware", readOnly: vm.isSealed, problems: $problems,
                  onSave: { problems = vm.save(form, itemIDs: ["LT-2"]); return problems.isEmpty }) {
            Section {
                Text(HardwareForm.help).font(.caption)
                Picker("Kind", selection: $form.kind) { ForEach(HardwareKind.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                TextValueRow(label: "Stamp (e.g. HDU5)", input: $form.label, presets: [HardwareForm.noStamp])
                WallPicker(vm: vm, label: "Wall", wallID: $form.wallID)
                TextField("Where", text: $form.location)
            }
            EvidenceSection(vm: vm, evidence: $form.evidence, checklistItemIDs: ["LT-2"], wallID: form.wallID)
        }
    }
}

struct ChimneyFormView: View {
    let vm: VisitViewModel
    @State var form: ChimneyForm
    @State private var problems: [String] = []
    var body: some View {
        FormSheet(title: "Chimney", readOnly: vm.isSealed, problems: $problems,
                  onSave: { problems = vm.save(form, itemIDs: ["RF-3"]); return problems.isEmpty }) {
            Section {
                ChoiceRow(label: "Material", options: ChimneyMaterial.allCases,
                          title: { $0.rawValue.replacingOccurrences(of: "_", with: " ") }, input: $form.material)
                FeetRow(label: "Width in plan", input: $form.planWidthFt)
                FeetRow(label: "Depth in plan", input: $form.planDepthFt)
                FeetRow(label: "Height above the roof", input: $form.heightAboveRoofFt)
                ChoiceRow(label: "Condition", options: Condition.allCases, title: { $0.rawValue.capitalized }, input: $form.condition)
                WallPicker(vm: vm, label: "Wall it's on", wallID: $form.wallID)
            }
            EvidenceSection(vm: vm, evidence: $form.evidence, checklistItemIDs: ["RF-3"], wallID: form.wallID)
        }
    }
}

struct RoofingFormView: View {
    let vm: VisitViewModel
    @State var form: RoofingForm
    @State private var problems: [String] = []
    var body: some View {
        FormSheet(title: "Roofing", readOnly: vm.isSealed, problems: $problems,
                  onSave: { problems = vm.save(form, itemIDs: ["RF-1"]); return problems.isEmpty }) {
            Section {
                Text(RoofingForm.help).font(.caption)
                ChoiceRow(label: "Roof covering", options: RoofingMaterial.allCases,
                          title: { $0.rawValue.replacingOccurrences(of: "_", with: " ") }, input: $form.material)
                IntRow(label: "Layers", input: $form.layers)
                ChoiceRow(label: "Roof sheathing", options: RoofSheathing.allCases,
                          title: { $0.rawValue.replacingOccurrences(of: "_", with: " ") }, input: $form.roofSheathing,
                          presets: ["No attic access"])
            }
            EvidenceSection(vm: vm, evidence: $form.evidence, checklistItemIDs: ["RF-1"], elementID: form.original?.id)
        }
    }
}

struct GroundSlopeFormView: View {
    let vm: VisitViewModel
    @State var form: GroundSlopeForm
    @State private var problems: [String] = []
    var body: some View {
        FormSheet(title: "Ground slope", readOnly: vm.isSealed, problems: $problems,
                  onSave: { problems = vm.save(form, itemIDs: ["ST-1"]); return problems.isEmpty }) {
            Section {
                Text(GroundSlopeForm.help).font(.caption)
                WallPicker(vm: vm, label: "Next to wall", wallID: $form.nearWallID)
                DirectionRow(label: "Downhill direction", input: $form.direction)
                FeetRow(label: "Drop", input: $form.dropFt)
                FeetRow(label: "Over a taped distance of", input: $form.overDistanceFt)
            }
            EvidenceSection(vm: vm, evidence: $form.evidence, checklistItemIDs: ["ST-1"], wallID: form.nearWallID)
        }
    }
}

struct PropertyLineFormView: View {
    let vm: VisitViewModel
    @State var form: PropertyLineForm
    @State private var problems: [String] = []
    var body: some View {
        FormSheet(title: "Property line: \(form.side.rawValue)", readOnly: vm.isSealed, problems: $problems,
                  onSave: { problems = vm.save(form, itemIDs: ["ST-2"]); return problems.isEmpty }) {
            Section {
                Text(PropertyLineForm.help).font(.caption)
                Picker("Side", selection: $form.side) { ForEach(PropertyLineSide.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) } }
                WallPicker(vm: vm, label: "Taped from wall", wallID: $form.fromWallID)
                FeetRow(label: "Distance to the line", input: $form.distanceFt)
                Picker("How you know where the line is", selection: $form.identifiedBy) {
                    Text("Pick one").tag(LineIdentifiedBy?.none)
                    ForEach(LineIdentifiedBy.allCases, id: \.self) { Text($0.label).tag(Optional($0)) }
                }
                TextField("Note (e.g. which marker)", text: $form.identifiedNote, axis: .vertical)
            }
            EvidenceSection(vm: vm, evidence: $form.evidence, checklistItemIDs: ["ST-2"], wallID: form.fromWallID)
        }
    }
}

struct NearbyFormView: View {
    let vm: VisitViewModel
    @State var form: NearbyStructureForm
    @State private var problems: [String] = []
    var body: some View {
        FormSheet(title: "Nearby structure", readOnly: vm.isSealed, problems: $problems,
                  onSave: { problems = vm.save(form, itemIDs: ["ST-3"]); return problems.isEmpty }) {
            Section {
                Text(NearbyStructureForm.help).font(.caption)
                Picker("What", selection: $form.kind) {
                    Text("Pick").tag("")
                    ForEach(NearbyStructureForm.kinds, id: \.self) { Text($0).tag($0) }
                }
                TextField("Description", text: $form.description)
                WallPicker(vm: vm, label: "Taped from wall", wallID: $form.fromWallID)
                FeetRow(label: "Distance", input: $form.distanceFt)
            }
            EvidenceSection(vm: vm, evidence: $form.evidence, checklistItemIDs: ["ST-3"], wallID: form.fromWallID)
        }
    }
}

struct UtilityFormView: View {
    let vm: VisitViewModel
    @State var form: UtilityForm
    @State private var problems: [String] = []
    var body: some View {
        FormSheet(title: form.kind.label, readOnly: vm.isSealed, problems: $problems,
                  onSave: { problems = vm.save(form, itemIDs: [form.kind.checklistItemID]); return problems.isEmpty }) {
            Section {
                Text(form.kind.help).font(.caption)
                WallValueRow(vm: vm, label: "Wall it's on", input: $form.wallID)
            }
            EvidenceSection(vm: vm, evidence: $form.evidence, checklistItemIDs: [form.kind.checklistItemID],
                            wallID: form.wallID.value)
        }
    }
}

struct MeasurementFormView: View {
    let vm: VisitViewModel
    @State var form: MeasurementForm
    @State private var problems: [String] = []
    var body: some View {
        FormSheet(title: form.kind.label, readOnly: vm.isSealed, problems: $problems,
                  onSave: { problems = vm.saveMeasurement(form); return problems.isEmpty }) {
            Section {
                if form.kind == .tapeCheck { Text(MeasurementForm.help).font(.caption) }
                TextField("From (e.g. outside face, front-left corner)", text: $form.from, axis: .vertical)
                TextField("To", text: $form.to, axis: .vertical)
                FeetRow(label: "Taped length", input: $form.lengthFt)
                Picker("Along wall", selection: Binding(get: { form.wallID }, set: { id in
                    if let id, let w = vm.draft.floorplan.walls.first(where: { $0.id == id }), form.kind == .tapeCheck {
                        form.usePlanLength(of: w)
                    } else { form.wallID = id }
                })) {
                    Text("None").tag(String?.none)
                    ForEach(vm.draft.floorplan.walls, id: \.id) { w in Text(vm.wallLabel(w.id)).tag(Optional(w.id)) }
                }
            }
            if form.kind == .tapeCheck {
                Section("Same distance on the scanned plan") {
                    FeetRow(label: "Plan length", input: $form.planLengthFt, presets: [MeasurementForm.noPlan])
                    if let d = form.differenceIn { Text("Tape minus plan: \(Units.inchesText(d))") }
                    if let w = form.scaleWarning { Text(w).foregroundStyle(Brand.warning) }
                }
            }
            EvidenceSection(vm: vm, evidence: $form.evidence, checklistItemIDs: form.kind == .tapeCheck ? ["BLD-3"] : [],
                            wallID: form.wallID)
        }
    }
}

struct YardFormView: View {
    let vm: VisitViewModel
    @State var form: YardForm
    @State private var problems: [String] = []
    var body: some View {
        FormSheet(title: "Yard", readOnly: vm.isSealed, problems: $problems,
                  onSave: { problems = vm.run { try vm.saver.saveYard(form) }; return problems.isEmpty }) {
            Section {
                TakePhotoButton(vm: vm, title: "Take a yard photo", checklistItemIDs: ["ST-4"]) { ids in
                    form.photos.append(contentsOf: ids)
                }
                if !form.photos.isEmpty { Text("Photos: \(form.photos.joined(separator: ", "))").font(.caption) }
                TextField("Note (slope, trees, access for equipment)", text: $form.note, axis: .vertical)
            }
        }
    }
}
