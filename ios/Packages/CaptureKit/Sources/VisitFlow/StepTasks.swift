import CaptureModels
import FloorPlan
import Foundation

// The step screens as cards: one card per thing to do, and the card is how you do it. Nothing is listed twice: a
// checklist item belongs to exactly one card (StepTaskTests checks this for every standard and job-type item).

/// Something recorded, shown inside its card ("Kitchen: ceiling 8' 0\"").
public struct TaskRecord: Equatable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var detail: String?
    /// A value is still missing on it.
    public var attention: Bool
    /// v2: a saved scan that can still be placed in the building: its scan frame.
    public var placeFrameID: String?
    /// Tapping it opens something (a form, or placing a scan).
    public var opens: Bool
    public init(id: String, title: String, detail: String? = nil, attention: Bool = false,
                placeFrameID: String? = nil, opens: Bool = true) {
        self.id = id; self.title = title; self.detail = detail; self.attention = attention
        self.placeFrameID = placeFrameID; self.opens = opens
    }
}

public struct StepTask: Equatable, Sendable, Identifiable {
    public enum Status: Equatable, Sendable {
        case todo
        /// Started; what is still needed, in a few words.
        case partly(String)
        case done
        /// Closed with a reason by the engineer.
        case skipped(String)

        public var isOpen: Bool {
            switch self { case .todo, .partly: return true; case .done, .skipped: return false }
        }
    }

    /// What tapping the card does.
    public enum Action: Equatable, Sendable {
        case gps
        case photo(itemID: String)
        case building(id: String?)
        case floor(FloorID, buildingID: String)
        case scan
        case openings
        case wallType
        case walls
        case members([MemberType])
        case bearingWalls
        /// Place framing on the floor plan (FramingPlacement.swift).
        case framingPlan
        case foundation, sheathing, hardware, roofing, chimney
        /// What is under a new post location today (remodel, REM-4).
        case postSupport
        case groundSlope, propertyLines, nearby, yard
        case utility(UtilityKind)
        case tapeCheck(buildingID: String)
        case question(key: String)
        /// v2: a LiDAR mesh scan, or video with position.
        case meshScan(MeshKind)
        case video
        /// No form covers it: the engineer ticks it off by hand.
        case markDone(itemID: String)
    }

    public var id: String
    public var title: String
    /// One short line: what to do, or what was recorded.
    public var detail: String?
    /// SF Symbol name.
    public var icon: String
    public var status: Status
    public var action: Action
    /// The word on the card's button.
    public var actionTitle: String
    /// Checklist items this card stands for.
    public var itemIDs: [String]
    public var required: Bool
    public var records: [TaskRecord]
    /// Why it can't be opened yet ("Scan a room first."), or nil. Tapping the card then opens that step.
    public var blocked: String?
    /// The visit mode made this card optional: it is shown under "Optional for this visit" and never counted.
    public var optionalForMode: Bool = false
    /// "Closed by pin 3" when drawing pins closed (some of) this card's items; nil otherwise.
    public var pinLabel: String? = nil
    /// Every one of those pins says "as drawn": the card shows a tick instead of the "skipped" dash.
    public var pinConfirmed: Bool = false
    public var blockedStep: VisitStep? {
        guard let b = blocked else { return nil }
        return b.hasPrefix("Scan") ? .rooms : b.hasPrefix("Measure") ? .wallTypes : .building
    }
}

public struct StepGroup: Equatable, Sendable, Identifiable {
    public var title: String?
    public var tasks: [StepTask]
    public var id: String { title ?? "main" }
}

extension VisitStep {
    /// One short line under the step's title.
    public var summary: String {
        switch self {
        case .arrive: return "Two photos before you go in."
        case .building: return "Set where measuring starts, then each floor."
        case .drawings: return "Pin each thing you check on the drawings."
        case .rooms: return "Walk each room slowly with the camera."
        case .wallTypes: return "Measure each kind of wall once, at a door or window."
        case .structure: return "Record what you can see. Skip what you can't."
        case .site: return "Slope, property lines and the yard."
        case .utilities: return "A photo of each, and the wall it's on."
        case .scans3D: return "Extra evidence, if it helps."
        case .measurements: return "Two tape measurements check the scan."
        case .questions: return "What the office needs to know."
        case .review: return "Finish what's left, then lock the visit."
        }
    }

    public var icon: String {
        switch self {
        case .arrive: return "mappin.and.ellipse"
        case .building: return "house"
        case .drawings: return "mappin.circle"
        case .rooms: return "camera.metering.matrix"
        case .wallTypes: return "square.split.2x1"
        case .structure: return "square.grid.3x3"
        case .site: return "tree"
        case .utilities: return "bolt"
        case .scans3D: return "cube.transparent"
        case .measurements: return "ruler"
        case .questions: return "questionmark.bubble"
        case .review: return "checkmark.seal"
        }
    }
}

public enum StepTasks {
    /// Short names for the standard items (the checklist's own titles are written for the office).
    public static let shortTitles: [String: String] = [
        "ARR-1": "House front", "ARR-2": "Address number", "ARR-3": "Location and time",
        "BLD-1": "Starting corner and directions", "BLD-2": "North angle", "BLD-3": "Two tape measurements",
        "WT-1": "Wall thickness", "RM-1": "Scan the rooms", "RM-2": "Ceiling heights", "RM-3": "Doors and windows",
        "FL-1": "Floor details", "FR-1": "Floor joists", "FR-2": "Ceiling and rafters",
        "FR-3": "Beams and posts", "FR-4": "Bearing walls", "FN-1": "Foundation and footing",
        "FN-2": "Crawl space and sill plate", "FN-3": "Anchor bolts", "LT-1": "Wall sheathing",
        "LT-2": "Hold-downs and straps", "RF-1": "Roofing", "RF-2": "Roof slope", "RF-3": "Chimney",
        "ST-1": "Ground slope", "ST-2": "Property lines", "ST-3": "Nearby structures", "ST-4": "Yard photos",
        "UT-1": "Electrical panel", "UT-2": "Water heater", "UT-3": "Gas meter",
        "DM-1": "Damage photos", "WA-1": "Work area photos",
        "BLD-4": "Outside wall finish", "FL-2": "Plate height", "GC-6": "Slab moisture barrier",
        "GC-7": "Attic clear height", "REM-4": "Under a new post",
    ]

    public static func shortTitle(_ item: ChecklistEntry) -> String {
        (item.source == .standard ? shortTitles[item.id] : nil) ?? item.title
    }

    /// The step's cards, required ones first.
    public static func groups(_ step: VisitStep, in d: VisitDraft) -> [StepGroup] {
        var groups: [StepGroup]
        switch step {
        case .arrive: groups = [StepGroup(title: nil, tasks: arrive(d))]
        case .building: groups = [StepGroup(title: nil, tasks: building(d))]
        case .rooms: groups = [StepGroup(title: nil, tasks: rooms(d))]
        case .wallTypes: groups = [StepGroup(title: nil, tasks: wallTypes(d))]
        case .structure: groups = structure(d)
        case .site: groups = [StepGroup(title: nil, tasks: site(d))]
        case .utilities: groups = [StepGroup(title: nil, tasks: utilities(d))]
        case .scans3D: groups = [StepGroup(title: nil, tasks: scans3D(d))]
        case .measurements: groups = [StepGroup(title: nil, tasks: measurements(d))]
        case .questions: groups = [StepGroup(title: nil, tasks: questions(d))]
        // "Check drawings" has one card per downloaded drawing (`DrawingPins.cards`), built by the screen from the
        // project download; it stands for no checklist item of its own.
        case .review, .drawings: return []
        }
        // Items no card above stands for: damage photos, job-type extras, extra checklist items.
        let used = Set(groups.flatMap(\.tasks).flatMap(\.itemIDs))
        let rest = StepItems.uncovered(step, in: d).filter { !used.contains($0.id) }.map { other($0, d) }
        let needed = rest.filter(\.required), optional = rest.filter { !$0.required }
        if !needed.isEmpty {
            if groups.count == 1, groups[0].title == nil { groups[0].tasks += needed } else {
                groups.append(StepGroup(title: "Also for this job", tasks: needed))
            }
        }
        if !optional.isEmpty {
            if let i = groups.firstIndex(where: { $0.title == optionalTitle }) { groups[i].tasks += optional } else {
                groups.append(StepGroup(title: optionalTitle, tasks: optional))
            }
        }
        // Cards the visit mode made optional sit together under one header, after everything that is needed.
        var notNeeded: [StepTask] = []
        for i in groups.indices {
            notNeeded += groups[i].tasks.filter(\.optionalForMode)
            groups[i].tasks.removeAll(where: \.optionalForMode)
        }
        if !notNeeded.isEmpty { groups.append(StepGroup(title: VisitMode.optionalHeader, tasks: notNeeded)) }
        return groups.filter { !$0.tasks.isEmpty }
    }

    public static let optionalTitle = "Only if you can see it"

    /// Required cards still open on the step.
    public static func openCount(_ step: VisitStep, in d: VisitDraft) -> Int {
        groups(step, in: d).flatMap(\.tasks).filter { $0.required && $0.status.isOpen }.count
    }

    // MARK: status

    /// How the checklist items behind a card stand together.
    static func status(_ ids: [String], in d: VisitDraft, hasRecords: Bool = false) -> StepTask.Status {
        let items = ids.compactMap { id in d.checklist.first { $0.id == id } }
        let counted = items.contains(where: \.required) ? items.filter(\.required) : items
        guard !counted.isEmpty else { return hasRecords ? .done : .todo }
        let missing = counted.filter { ItemState.of($0, in: d) == .missing }
        if missing.isEmpty {
            let reasons = counted.compactMap { i -> String? in
                if case .closedWithReason(let r) = ItemState.of(i, in: d) { return r } else { return nil }
            }
            return reasons.count == counted.count ? .skipped(reasons[0]) : .done
        }
        if missing.count < counted.count {
            return .partly("Still needed: " + missing.map { lowerFirst(shortTitle($0)) }.joined(separator: ", "))
        }
        return hasRecords ? .partly("Open it to finish the details") : .todo
    }

    /// The visit's checklist has this item and it is neither done nor closed with a reason.
    static func isOpen(_ id: String, in d: VisitDraft) -> Bool {
        d.checklist.first { $0.id == id }.map { ItemState.of($0, in: d) == .missing } ?? false
    }

    /// "4", "4.5".
    static func plain(_ v: Double) -> String { v.rounded() == v && abs(v) < 1e9 ? String(Int(v)) : String(v) }

    static func lowerFirst(_ s: String) -> String { s.prefix(1).lowercased() + s.dropFirst() }

    static func isRequired(_ ids: [String], in d: VisitDraft, else fallback: Bool = true) -> Bool {
        let items = ids.compactMap { id in d.checklist.first { $0.id == id } }
        return items.isEmpty ? fallback : items.contains(where: \.required)
    }

    /// `scope`: the checklist items that decide whether the card is needed, when the card itself stands for none
    /// (the second floor's card follows FL-1, a second building's tape card follows BLD-3). Default: `items`.
    static func task(_ id: String, _ title: String, _ detail: String?, icon: String, items: [String],
                     action: StepTask.Action, button: String, records: [TaskRecord] = [], blocked: String? = nil,
                     status: StepTask.Status? = nil, required: Bool? = nil, scope: [String]? = nil,
                     in d: VisitDraft) -> StepTask {
        let deciding = (scope ?? items).compactMap { id in d.checklist.first { $0.id == id } }
        let needed = required ?? (deciding.isEmpty ? true : deciding.contains(where: \.required))
        let pin = PinClosing.cardLabel(items, in: d)
        return StepTask(id: id, title: title, detail: detail, icon: icon,
                        status: status ?? Self.status(items, in: d, hasRecords: !records.isEmpty), action: action,
                        actionTitle: button, itemIDs: items.filter { id in d.checklist.contains { $0.id == id } },
                        required: needed, records: records, blocked: blocked,
                        optionalForMode: !needed && deciding.contains { $0.modeScope != nil },
                        pinLabel: pin?.text, pinConfirmed: pin?.confirmed ?? false)
    }

    static func name(_ id: String, _ d: VisitDraft) -> String { DisplayNames.element(id, in: d) }

    // MARK: steps

    static func arrive(_ d: VisitDraft) -> [StepTask] {
        let recorded = d.arrivalGPS != nil || d.arrivalGPSNullReason != nil
        return [
            photo("ARR-1", "Photo from the street", icon: "house", d),
            photo("ARR-2", "Close enough to read", icon: "number", d),
            task("gps", "Location and time", "Recorded for you", icon: "location", items: ["ARR-3"], action: .gps,
                 button: "Try again", status: recorded ? .done : nil, required: true, in: d),
        ]
    }

    static func photo(_ item: String, _ hint: String, icon: String, _ d: VisitDraft) -> StepTask {
        let n = d.photos.filter { $0.checklistItemIDs.contains(item) }.count
        return task(item, shortTitles[item] ?? item, n == 0 ? hint : "\(n) photo\(n == 1 ? "" : "s")", icon: icon,
                    items: [item], action: .photo(itemID: item), button: n == 0 ? "Photo" : "Add", in: d)
    }

    static func building(_ d: VisitDraft) -> [StepTask] {
        let fp = d.floorplan
        guard !fp.buildings.isEmpty else {
            return [task("building-new", "Add the building", "Its starting corner and directions", icon: "house",
                         items: ["BLD-1", "BLD-2", "BLD-4", "FL-1", "FL-2"], action: .building(id: nil), button: "Add",
                         in: d)]
        }
        var out: [StepTask] = []
        for (n, b) in fp.buildings.enumerated() {
            let set = BuildingSetup.hasOriginWords(b)
            let closed = status(["BLD-1"], in: d)
            let north = b.values.northAngleDeg.map { "North \(Int($0.rounded()))°" }
                ?? (b.evidence.nullReasons["north_angle_deg"] != nil ? nil : "north not set")
            var s: StepTask.Status = set ? .done : .todo
            if !set, case .skipped = closed { s = closed }
            // Round 3: the outside wall finish is part of this card (item BLD-4).
            let finishOpen = b.values.exteriorWallFinish == nil && b.evidence.nullReasons["exterior_wall_finish"] == nil
            if set, finishOpen, isOpen("BLD-4", in: d) { s = .partly("Still needed: outside wall finish") }
            // The checklist items sit on the first building's card; every building needs its own corner.
            out.append(task("building-\(b.id)", b.values.name,
                            set ? ([DisplayNames.shortCorner(b.values.origin)] + [north].compactMap { $0 }).joined(separator: " · ")
                                : "Pick the corner you measure from",
                            icon: "house", items: n == 0 ? ["BLD-1", "BLD-2", "BLD-4"] : [], action: .building(id: b.id),
                            button: set ? "Edit" : "Set up", status: s, required: true, in: d))
            for f in b.values.floorIDs {
                let rec = fp.floors.first { $0.id == f.rawValue }
                let first = n == 0 && f == b.values.floorIDs.first
                var s: StepTask.Status = rec == nil ? .todo : .done
                if rec == nil, case .skipped(let r) = status(["FL-1"], in: d) { s = .skipped(r) }
                // Round 3: the plate height is part of each floor's card (item FL-2).
                if let r = rec, r.values.plateHeightFt == nil, r.evidence.nullReasons["plate_height_ft"] == nil,
                   isOpen("FL-2", in: d) {
                    s = .partly("Still needed: plate height")
                }
                let detail = rec.map { r in
                    [r.values.ceilingHeightFt.map { "Ceiling \(Units.feetInches($0))" },
                     r.values.floorDepthIn.map { "floor depth \(Units.inchesText($0))" }]
                        .compactMap { $0 }.joined(separator: " · ")
                } ?? "Level, ceiling height, floor depth, roof slope"
                out.append(task("floor-\(b.id)-\(f.rawValue)", f.label, detail.isEmpty ? "Recorded" : detail,
                                icon: "square.stack.3d.up", items: first ? ["FL-1", "FL-2"] : [],
                                action: .floor(f, buildingID: b.id), button: rec == nil ? "Add" : "Edit", status: s,
                                scope: ["FL-1", "FL-2"], in: d))
            }
        }
        return out
    }

    static func rooms(_ d: VisitDraft) -> [StepTask] {
        let fp = d.floorplan
        let gaps = FloorPlanChecks.roomsMissing(d).count
        let noBuilding = fp.buildings.isEmpty ? "Set up the building first." : nil
        let records = fp.rooms.map { r in
            let reason = r.evidence.nullReasons["ceiling_height_ft"]
            return TaskRecord(id: r.id, title: DisplayNames.room(r, in: d),
                              detail: r.values.ceilingHeightFt.map { "Ceiling \(Units.feetInches($0))" }
                                ?? reason.map { "Ceiling: \($0)" } ?? "Add the ceiling height",
                              attention: r.values.ceilingHeightFt == nil && reason == nil)
        }
        var scan: StepTask.Status = status(["RM-1", "RM-2"], in: d, hasRecords: !records.isEmpty)
        if gaps > 0 { scan = .partly("\(gaps) thing\(gaps == 1 ? "" : "s") to check in the scan") }
        if fp.rooms.isEmpty, case .done = scan { scan = .todo }
        let openings = fp.openings.map {
            TaskRecord(id: $0.id, title: name($0.id, d), detail: $0.values.widthFt.map { "\(Units.feetInches($0)) wide" },
                       attention: $0.values.widthFt == nil)
        }
        return [
            task("rooms", records.isEmpty ? "Scan a room" : "Rooms",
                 records.isEmpty ? "Open space? Scan it once, as one room."
                    : "\(records.count) room\(records.count == 1 ? "" : "s") scanned",
                 icon: "camera.metering.matrix", items: ["RM-1", "RM-2"], action: .scan,
                 button: records.isEmpty ? "Start scan" : "Scan another", records: records, blocked: noBuilding,
                 status: scan, in: d),
            task("openings", "Doors and windows",
                 openings.isEmpty ? "The scan finds most of them" : "Check the sizes the scan found",
                 icon: "door.left.hand.open", items: ["RM-3"], action: .openings, button: "Add", records: openings,
                 blocked: fp.walls.isEmpty ? "Scan a room first." : nil, in: d),
        ]
    }

    static func wallTypes(_ d: VisitDraft) -> [StepTask] {
        let fp = d.floorplan
        let types = fp.wallTypes.map { t in
            TaskRecord(id: t.id, title: DisplayNames.wallType(t),
                       detail: t.values.thicknessIn.map { "\(Units.inchesText($0)) thick" } ?? "Thickness not measured",
                       attention: t.values.thicknessIn == nil && t.evidence.nullReasons["thickness_in"] == nil)
        }
        let open = fp.walls.filter { !WallAssignment.isAssigned($0) }.count
        var type = status(["WT-1"], in: d, hasRecords: !types.isEmpty)
        if types.isEmpty, case .done = type { type = .todo }
        var out = [task("walltypes", types.isEmpty ? "Measure a wall" : "Wall types",
                        types.isEmpty ? "Usually one outside wall and one inside wall"
                            : "\(types.count) measured",
                        icon: "ruler", items: ["WT-1"], action: .wallType, button: types.isEmpty ? "Measure" : "Add another",
                        records: types, blocked: fp.walls.isEmpty ? "Scan a room first." : nil, status: type, in: d)]
        if !fp.walls.isEmpty {
            out.append(task("walls", "Match walls to a type",
                            open == 0 ? "All \(fp.walls.count) walls have a type"
                                : "\(fp.walls.count - open) of \(fp.walls.count) walls done",
                            icon: "square.split.2x1", items: [], action: .walls, button: open == 0 ? "Edit" : "Match",
                            blocked: fp.wallTypes.isEmpty ? "Measure a wall first." : nil,
                            status: open == 0 ? .done : .todo, scope: ["WT-1"], in: d))
        }
        return out
    }

    static func members(_ types: [MemberType], _ d: VisitDraft) -> [TaskRecord] {
        d.structure.members.filter { types.contains($0.values.type) }.map {
            TaskRecord(id: $0.id, title: name($0.id, d), detail: $0.values.nominal.map { "Size \($0)" } ?? "Size not checked")
        }
    }

    static func structure(_ d: VisitDraft) -> [StepGroup] {
        let s = d.structure, fp = d.floorplan
        let floor: [MemberType] = [.joist], ceiling: [MemberType] = [.ceilingJoist, .rafter]
        let beams: [MemberType] = [.beam, .header, .girder, .post, .stud]
        func list(_ ids: [String], _ detail: (String) -> String? = { _ in nil }) -> [TaskRecord] {
            ids.map { TaskRecord(id: $0, title: name($0, d), detail: detail($0)) }
        }
        let floorRecords = members(floor, d), ceilingRecords = members(ceiling, d), beamRecords = members(beams, d)
        let framing = [
            task("joists", "Floor joists", "Size, spacing, span and direction", icon: "line.3.horizontal",
                 items: ["FR-1"], action: .members(floor), button: floorRecords.isEmpty ? "Add" : "Add another",
                 records: floorRecords, in: d),
            task("ceiling", "Ceiling and rafters", "Over the work area", icon: "triangle",
                 items: ["FR-2"], action: .members(ceiling), button: ceilingRecords.isEmpty ? "Add" : "Add another",
                 records: ceilingRecords, in: d),
            task("beams", "Beams and posts", "Headers and girders too", icon: "square.split.bottomrightquarter",
                 items: ["FR-3"], action: .members(beams), button: beamRecords.isEmpty ? "Add" : "Add another",
                 records: beamRecords, in: d),
            FramingPlacement.card(d),
        ]
        var foundation = [
            task("foundation", "Foundation", "Type, footing, crawl space and anchor bolts", icon: "square.3.layers.3d.bottom.filled",
                 items: ["FN-1", "FN-2", "FN-3", FoundationForm.moistureBarrierItem], action: .foundation,
                 button: s.foundations.isEmpty ? "Add" : "Add another", records: list(s.foundations.map(\.id)), in: d),
        ]
        // Round 3, remodel only: what is under each new post location today.
        if d.checklist.contains(where: { $0.id == PostSupportForm.itemID }) {
            foundation.append(task("postsupports", "Under each new post", "Slab, footing or girder. No new post? Skip it with ⋯",
                                   icon: "arrow.down.to.line", items: [PostSupportForm.itemID], action: .postSupport,
                                   button: s.postSupports.isEmpty ? "Add" : "Add another",
                                   records: list(s.postSupports.map(\.id)) { id in
                                       s.postSupports.first { $0.id == id }?.values.supportKind?.label ?? "Not checked"
                                   }, in: d))
        }
        let building = fp.buildings.first
        let topFloor = building?.values.floorIDs.last ?? .first
        let slope = fp.floors.compactMap(\.values.roofSlopeInPerFt).first
        var roof = [
            task("roofing", "Roofing", "Material, layers and what's under it", icon: "house.lodge",
                 items: ["RF-1"], action: .roofing, button: s.roofing.isEmpty ? "Add" : "Add another",
                 records: list(s.roofing.map(\.id)), blocked: building == nil ? "Set up the building first." : nil, in: d),
            task("slope", "Roof slope", slope.map { "\(plain($0)) in per ft" } ?? "Inches of rise per foot",
                 icon: "angle", items: ["RF-2"], action: .floor(topFloor, buildingID: building?.id ?? ""),
                 button: slope == nil ? "Add" : "Edit", blocked: building == nil ? "Set up the building first." : nil, in: d),
            task("chimney", "Chimney", "No chimney? Skip it with ⋯", icon: "smoke",
                 items: ["RF-3"], action: .chimney, button: s.chimneys.isEmpty ? "Add" : "Add another",
                 records: list(s.chimneys.map(\.id)), in: d),
        ]
        // Round 3, garage conversion only: recorded on the top floor's form, like the roof slope.
        if d.checklist.contains(where: { $0.id == FloorForm.atticItem }) {
            let clear = fp.floors.compactMap(\.values.atticClearHeightFt).first
            roof.append(task("attic", "Attic clear height", clear.map { Units.feetInches($0) } ?? "Above the ceiling joists",
                             icon: "arrow.up.and.down", items: [FloorForm.atticItem],
                             action: .floor(topFloor, buildingID: building?.id ?? ""), button: clear == nil ? "Add" : "Edit",
                             blocked: building == nil ? "Set up the building first." : nil, in: d))
        }
        let bearing = fp.walls.filter { $0.values.bearing == true }.count
        let visible = [
            task("sheathing", "Wall sheathing", "Boards or plywood on the studs", icon: "rectangle.split.3x1",
                 items: ["LT-1"], action: .sheathing, button: s.sheathing.isEmpty ? "Add" : "Add another",
                 records: list(s.sheathing.map(\.id)), required: isRequired(["LT-1"], in: d, else: false), in: d),
            task("hardware", "Hold-downs and straps", "Metal connectors at walls and posts", icon: "wrench.and.screwdriver",
                 items: ["LT-2"], action: .hardware, button: s.hardware.isEmpty ? "Add" : "Add another",
                 records: list(s.hardware.map(\.id)), required: isRequired(["LT-2"], in: d, else: false), in: d),
            task("bearing", "Bearing walls", bearing == 0 ? "Only if confirmed on site" : "\(bearing) marked",
                 icon: "arrow.down.to.line", items: ["FR-4"], action: .bearingWalls, button: "Pick walls",
                 blocked: fp.walls.isEmpty ? "Scan a room first." : nil,
                 required: isRequired(["FR-4"], in: d, else: false), in: d),
        ]
        return [StepGroup(title: "Framing", tasks: framing), StepGroup(title: "Foundation", tasks: foundation),
                StepGroup(title: "Roof", tasks: roof), StepGroup(title: optionalTitle, tasks: visible)]
    }

    static func site(_ d: VisitDraft) -> [StepTask] {
        let s = d.site
        let slopes = s.groundSlopes.map {
            TaskRecord(id: $0.id, title: name($0.id, d), detail: $0.values.dropFt.map { "Drop \(Units.feetInches($0))" } ?? "Drop not taped")
        }
        let lines = s.propertyLines.map {
            TaskRecord(id: $0.id, title: name($0.id, d),
                       detail: "\($0.values.distanceFt.map(Units.feetInches) ?? "Not taped") · \($0.values.identifiedBy.label)")
        }
        let near = s.nearbyStructures.map {
            TaskRecord(id: $0.id, title: name($0.id, d),
                       detail: $0.values.distanceFt.map { "\(Units.feetInches($0)) away" } ?? "Distance not taped")
        }
        let yard = s.yard.photos.count
        return [
            task("slope", "Ground slope", "Next to the building", icon: "chart.line.downtrend.xyaxis",
                 items: ["ST-1"], action: .groundSlope, button: slopes.isEmpty ? "Add" : "Add another", records: slopes,
                 blocked: d.floorplan.buildings.isEmpty ? "Set up the building first." : nil, in: d),
            task("lines", "Property lines", lines.isEmpty ? "Distance to each side"
                    : "\(Set(s.propertyLines.map(\.values.side)).count) of 4 sides recorded",
                 icon: "square.dashed", items: ["ST-2"], action: .propertyLines,
                 button: lines.isEmpty ? "Add" : "Add another", records: lines, in: d),
            task("nearby", "Nearby structures", "Within 10 ft. None? Skip it with ⋯",
                 icon: "building.2", items: ["ST-3"], action: .nearby, button: near.isEmpty ? "Add" : "Add another",
                 records: near, in: d),
            task("yard", "Yard photos", yard == 0 ? "A few photos and a short note" : "\(yard) photo\(yard == 1 ? "" : "s")",
                 icon: "camera", items: ["ST-4"], action: .yard, button: yard == 0 ? "Add" : "Edit", in: d),
        ]
    }

    static func utilities(_ d: VisitDraft) -> [StepTask] {
        UtilityKind.allCases.map { k in
            let rec = d.site.utilities.first { $0.values.kind == k }
            let icon: String
            switch k { case .electricalPanel: icon = "bolt"; case .waterHeater: icon = "drop"; case .gasMeter: icon = "flame" }
            return task("utility-\(k.rawValue)", k.label,
                        rec.map { r in r.values.wallID.map { "On \(DisplayNames.wall($0, in: d))" } ?? "Recorded" }
                            ?? (k == .electricalPanel ? "Photo with the label readable" : "Photo, and which wall"),
                        icon: icon, items: [k.checklistItemID], action: .utility(k), button: rec == nil ? "Add" : "Edit",
                        status: rec != nil && status([k.checklistItemID], in: d) == .todo
                            ? .partly("Add a photo or the wall") : nil, in: d)
        }
    }

    /// v2: one card per kind of mesh scan, and one for video. All optional. The words for a scan's placement come from
    /// `Scans3DStepModel`.
    static func scans3D(_ d: VisitDraft) -> [StepTask] {
        let m = Scans3DStepModel(draft: d)
        /// "MESH-1 · Exterior · 6 min" -> "Scan 1 · 6 min": the card already says what it is.
        func short(_ title: String, _ n: Int, _ word: String, drop: String?) -> String {
            let parts = title.components(separatedBy: " · ").dropFirst().filter { $0 != drop }
            return (["\(word) \(n)"] + parts).joined(separator: " · ")
        }
        func record(_ id: String, _ title: String, _ placement: String, _ canPlace: Bool, _ frame: String?) -> TaskRecord {
            TaskRecord(id: id, title: title, detail: canPlace ? "Tap to place it in the building" : placement,
                       attention: canPlace, placeFrameID: canPlace ? frame : nil, opens: canPlace)
        }
        let kinds: [(MeshKind, String, String, String)] = [
            (.exterior, "Outside of the house", "Walk around it, about 6 ft away", "house"),
            (.attic, "Attic", "Only if it's safe to go in", "triangle"),
            (.crawlspace, "Crawl space", "Only if it's safe to go in", "arrow.down.to.line"),
            (.other, "Another area", "Anything else worth showing", "cube.transparent"),
        ]
        var out = kinds.map { kind, title, hint, icon -> StepTask in
            let rows = m.meshRows.filter { $0.kind == kind }.enumerated().map { n, r in
                record(r.id, short(r.title, n + 1, "Scan", drop: Scans3DStepModel.kindLabel(kind)), r.placement, r.canPlace, r.scanFrameID)
            }
            return task("mesh-\(kind.rawValue)", title, rows.isEmpty ? hint : "\(rows.count) scan\(rows.count == 1 ? "" : "s")",
                        icon: icon, items: [], action: .meshScan(kind), button: rows.isEmpty ? "Scan" : "Scan again",
                        records: rows, required: false, in: d)
        }
        let videos = m.videoRows.enumerated().map { n, r in
            record(r.id, short(r.title, n + 1, "Video", drop: nil), r.placement, r.canPlace, r.scanFrameID)
        }
        out.append(task("video", "Video", videos.isEmpty ? "A slow walk-through" : "\(videos.count) recorded", icon: "video",
                        items: [], action: .video, button: videos.isEmpty ? "Record" : "Record more", records: videos,
                        required: false, in: d))
        return out
    }

    static func measurements(_ d: VisitDraft) -> [StepTask] {
        let all = d.measurements.measurements
        func record(_ m: Record<MeasurementValues>) -> TaskRecord {
            TaskRecord(id: m.id, title: name(m.id, d),
                       detail: [m.values.lengthFt.map(Units.feetInches) ?? "Not taped",
                                m.values.differenceIn.map { "\(Units.inchesText(abs($0))) off the scan" }]
                        .compactMap { $0 }.joined(separator: " · "),
                       attention: m.values.lengthFt == nil)
        }
        guard !d.floorplan.buildings.isEmpty else {
            return [task("tape", "Two tape measurements", nil, icon: "ruler", items: ["BLD-3"],
                         action: .tapeCheck(buildingID: ""), button: "Add", blocked: "Set up the building first.", in: d)]
        }
        return d.floorplan.buildings.enumerated().map { n, b in
            let mine = all.filter { $0.values.kind == .tapeCheck && $0.values.buildingID == b.id }
            let taped = mine.filter { $0.values.lengthFt != nil }.count
            var s: StepTask.Status = taped >= 2 ? .done : taped == 1 ? .partly("1 more to go") : .todo
            if taped < 2, case .skipped(let r) = status(["BLD-3"], in: d) { s = .skipped(r) }
            let extra = n == 0 ? all.filter { $0.values.kind != .tapeCheck } : []
            return task("tape-\(b.id)", d.floorplan.buildings.count == 1 ? "Tape two long walls" : "\(b.values.name): two long walls",
                        taped == 0 ? "For example the full front and the full side" : "\(min(taped, 2)) of 2 measured",
                        icon: "ruler", items: n == 0 ? ["BLD-3"] : [], action: .tapeCheck(buildingID: b.id),
                        button: mine.isEmpty ? "Add" : "Add another", records: (mine + extra).map(record), status: s,
                        scope: ["BLD-3"], in: d)
        }
    }

    static func questions(_ d: VisitDraft) -> [StepTask] {
        QuestionListModel(draft: d, log: nil).rows.map { row in
            var s: StepTask.Status, detail: String?
            switch row.state {
            case .open: s = .todo; detail = row.unknownType == nil ? nil : "Answer in words"
            case .answered: s = .done; detail = "Answered"
            case .closedWithReason(let r): s = .skipped(r)
            case .problem(let p): s = .partly(p.joined(separator: "; "))
            }
            let item = d.checklist.first { $0.source == .planGen && ($0.questionKey == row.key || $0.title == row.question) }
            return StepTask(id: "q-\(row.key)", title: row.question, detail: detail, icon: "questionmark.bubble", status: s,
                            action: .question(key: row.key), actionTitle: s == .todo ? "Answer" : "Edit",
                            itemIDs: item.map { [$0.id] } ?? [], required: true, records: [], blocked: nil)
        }
    }

    /// The card for an extra item that belongs to no step (shown on Review).
    public static func card(for item: ChecklistEntry, in d: VisitDraft) -> StepTask { other(item, d) }

    /// An item no form covers: a photo, or ticked off by hand.
    static func other(_ i: ChecklistEntry, _ d: VisitDraft) -> StepTask {
        let n = d.photos.filter { $0.checklistItemIDs.contains(i.id) }.count
        let byPhoto = i.how == .photo
        return task(i.id, shortTitle(i), n > 0 ? "\(n) photo\(n == 1 ? "" : "s")" : (i.where ?? (i.id == "WA-1" ? "From 4 sides" : i.why)),
                    icon: byPhoto ? "camera" : "checklist", items: [i.id],
                    action: byPhoto ? .photo(itemID: i.id) : .markDone(itemID: i.id),
                    button: byPhoto ? (n == 0 ? "Photo" : "Add") : "Mark done", required: i.required, in: d)
    }
}

// MARK: review, one row per step

public struct ReviewStepRow: Equatable, Sendable, Identifiable {
    public var step: VisitStep
    /// What is left, in a few words each.
    public var left: [String]
    public var id: String { step.rawValue }
}

extension ReviewModel {
    /// What is left, gathered by step (each step once), and anything that belongs to no step. A step's lines are its
    /// open cards, so the count here is the count on the step.
    public func leftByStep(in d: VisitDraft) -> (steps: [ReviewStepRow], other: [Todo]) {
        let all = todo(in: d)
        let rows = VisitStep.allCases.filter { $0 != .review }.compactMap { s -> ReviewStepRow? in
            let cards = StepTasks.groups(s, in: d).flatMap(\.tasks).filter { $0.required && $0.status.isOpen }.map(\.title)
            if !cards.isEmpty { return ReviewStepRow(step: s, left: cards) }
            // Something blocks finishing that no card shows (e.g. the origin check after a scan).
            let rest = all.filter { $0.step == s }.map(\.message)
            return rest.isEmpty ? nil : ReviewStepRow(step: s, left: rest)
        }
        return (rows, all.filter { $0.step == nil || $0.step == .review })
    }
}

extension DisplayNames {
    /// "Front-left corner" from "Front-left outside corner of the house, as seen from the street".
    public static func shortCorner(_ origin: String) -> String {
        guard OriginPresets.corners.contains(origin), let r = origin.range(of: " outside corner") else { return origin }
        return origin[..<r.lowerBound] + " corner"
    }
}
