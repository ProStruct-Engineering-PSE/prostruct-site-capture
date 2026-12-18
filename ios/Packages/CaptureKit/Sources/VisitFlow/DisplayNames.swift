import CaptureModels
import Foundation

// UX-S11: one place that turns internal IDs and raw values into words an engineer reads on site. The screens never
// show "W-3", "IMG_004", "asphalt_shingle" or "plan_gen": they call these. IDs stay in the package and the logs.

public enum DisplayNames {
    // MARK: walls

    /// "Kitchen – north wall, 12' 4"", "Wall between Kitchen and Dining room, 9' 0"", "Outside wall 3, 20' 0"".
    public static func wall(_ id: String, in d: VisitDraft) -> String {
        guard let w = d.floorplan.walls.first(where: { $0.id == id }) else { return "A wall no longer on the plan" }
        return "\(wallPlace(w, in: d)), \(Units.feetInches(w.values.lengthFt))"
    }

    /// The wall's place without its length: "Kitchen – north wall".
    public static func wallPlace(_ w: Record<WallValues>, in d: VisitDraft) -> String {
        let rooms = d.floorplan.rooms.filter { $0.values.wallIDs.contains(w.id) }
        if rooms.count >= 2 {
            let names = rooms.map(\.values.name)
            return "Wall between \(names.dropLast().joined(separator: ", ")) and \(names.last ?? "")"
        }
        if let r = rooms.first { return "\(r.values.name) – \(facing(w, room: r, in: d))" }
        let loose = d.floorplan.walls.filter { x in !d.floorplan.rooms.contains { $0.values.wallIDs.contains(x.id) } }
        let n = (loose.firstIndex { $0.id == w.id } ?? 0) + 1
        return "\(w.values.side == .exterior ? "Outside" : "Inside") wall \(n)"
    }

    /// "north wall" when the building's north angle is known, otherwise "wall 2" (its place in the room's list).
    static func facing(_ w: Record<WallValues>, room: Record<RoomValues>, in d: VisitDraft) -> String {
        let fp = d.floorplan
        let north = fp.buildings.first { $0.id == w.values.buildingID }?.values.northAngleDeg
        let roomWalls = room.values.wallIDs.compactMap { id in fp.walls.first { $0.id == id } }
        if let north, let bearing = outwardBearing(w, roomWalls: roomWalls, northAngleDeg: north) {
            return "\(compass(bearing)) wall"
        }
        return "wall \((room.values.wallIDs.firstIndex(of: w.id) ?? 0) + 1)"
    }

    /// Compass bearing (degrees clockwise from north) of the side of the wall that faces away from the room.
    static func outwardBearing(_ w: Record<WallValues>, roomWalls: [Record<WallValues>], northAngleDeg: Double) -> Double? {
        let dx = w.values.end.xFt - w.values.start.xFt, dy = w.values.end.yFt - w.values.start.yFt
        guard hypot(dx, dy) > 0.01, !roomWalls.isEmpty else { return nil }
        let mids = roomWalls.map { (($0.values.start.xFt + $0.values.end.xFt) / 2, ($0.values.start.yFt + $0.values.end.yFt) / 2) }
        let cx = mids.map(\.0).reduce(0, +) / Double(mids.count), cy = mids.map(\.1).reduce(0, +) / Double(mids.count)
        let mx = (w.values.start.xFt + w.values.end.xFt) / 2, my = (w.values.start.yFt + w.values.end.yFt) / 2
        var nx = -dy, ny = dx
        if nx * (mx - cx) + ny * (my - cy) < 0 { nx = -nx; ny = -ny }
        // Plan angles are counter-clockwise from x; north is `northAngleDeg` counter-clockwise from x.
        let theta = atan2(ny, nx) * 180 / .pi
        var bearing = (northAngleDeg - theta).truncatingRemainder(dividingBy: 360)
        if bearing < 0 { bearing += 360 }
        return bearing
    }

    static func compass(_ bearing: Double) -> String {
        switch bearing {
        case 45..<135: return "east"
        case 135..<225: return "south"
        case 225..<315: return "west"
        default: return "north"
        }
    }

    // MARK: photos and notes

    /// "Photo 4".
    public static func photo(_ id: String) -> String {
        Identifiers.number(in: id).map { "Photo \($0)" } ?? "Photo"
    }

    /// "Voice note 2 (0:12)".
    public static func note(_ id: String, in d: VisitDraft) -> String {
        let base = Identifiers.number(in: id).map { "Voice note \($0)" } ?? "Voice note"
        guard let n = d.notes.first(where: { $0.id == id }) else { return base }
        return "\(base) (\(duration(n.durationS)))"
    }

    /// "0:12", "1:05".
    public static func duration(_ seconds: Double) -> String {
        let s = max(0, Int(seconds.rounded()))
        return "\(s / 60):" + String(format: "%02d", s % 60)
    }

    /// "Photo 1, Photo 4".
    public static func photos(_ ids: [String]) -> String { ids.map(photo).joined(separator: ", ") }

    // MARK: any element

    /// Plain name of any record in the visit. Unknown IDs become "an item no longer in this visit".
    public static func element(_ id: String, in d: VisitDraft) -> String {
        let fp = d.floorplan, s = d.structure, site = d.site
        if let b = fp.buildings.first(where: { $0.id == id }) { return b.values.name }
        if let f = FloorID(rawValue: id), fp.floors.contains(where: { $0.id == id }) { return f.label }
        if let t = fp.wallTypes.first(where: { $0.id == id }) { return wallType(t) }
        if fp.walls.contains(where: { $0.id == id }) { return wall(id, in: d) }
        if let o = fp.openings.first(where: { $0.id == id }) {
            let wallText = fp.walls.first { $0.id == o.values.wallID }.map { wallPlace($0, in: d) } ?? "no wall"
            return "\(o.values.kind.label) in \(wallText)"
        }
        if let r = fp.rooms.first(where: { $0.id == id }) { return room(r, in: d) }
        if let m = s.members.first(where: { $0.id == id }) {
            let place = m.values.location.nonEmpty ?? m.values.roomID.flatMap { rid in fp.rooms.first { $0.id == rid }?.values.name }
            return place.map { "\(m.values.type.label), \($0)" } ?? m.values.type.label
        }
        if let f = s.foundations.first(where: { $0.id == id }) {
            let type = f.values.type?.label ?? "type not checked"
            return f.values.location.nonEmpty.map { "Foundation (\(type)), \($0)" } ?? "Foundation (\(type))"
        }
        if let x = s.sheathing.first(where: { $0.id == id }) {
            return "Wall sheathing (\(x.values.material?.label ?? "material not checked"))"
        }
        if let h = s.hardware.first(where: { $0.id == id }) {
            return [h.values.kind.label, h.values.label].compactMap { $0?.nonEmpty }.joined(separator: " ")
        }
        if let c = s.chimneys.first(where: { $0.id == id }) {
            return "Chimney (\(c.values.material?.label ?? "material not checked"))"
        }
        if let r = s.roofing.first(where: { $0.id == id }) {
            return "Roof covering (\(r.values.material?.label ?? "not checked"))"
        }
        if let p = s.postSupports.first(where: { $0.id == id }) {
            return p.values.location.nonEmpty.map { "Under a new post, \($0)" } ?? "Under a new post"
        }
        if let g = site.groundSlopes.first(where: { $0.id == id }) {
            let near = fp.walls.first { $0.id == g.values.nearWallID }.map { wallPlace($0, in: d) }
            return near.map { "Ground slope next to \($0)" } ?? "Ground slope"
        }
        if let p = site.propertyLines.first(where: { $0.id == id }) { return "Property line, \(p.values.side.label.lowercased())" }
        if let n = site.nearbyStructures.first(where: { $0.id == id }) { return n.values.kind.nonEmpty ?? "Nearby structure" }
        if let u = site.utilities.first(where: { $0.id == id }) { return u.values.kind.label }
        if let m = d.measurements.measurements.first(where: { $0.id == id }) { return measurement(m) }
        if d.photos.contains(where: { $0.id == id }) { return photo(id) }
        if d.notes.contains(where: { $0.id == id }) { return note(id, in: d) }
        if let item = d.checklist.first(where: { $0.id == id }) { return item.title }
        return "an item no longer in this visit"
    }

    /// "Wall type 1, 4 1/2" thick" (numbered as the engineer added them).
    public static func wallType(_ t: Record<WallTypeValues>) -> String {
        let n = Identifiers.number(in: t.id).map { "Wall type \($0)" } ?? "Wall type"
        return t.values.thicknessIn.map { "\(n), \(Units.inchesText($0)) thick" } ?? n
    }

    public static func wallType(_ id: String, in d: VisitDraft) -> String {
        d.floorplan.wallTypes.first { $0.id == id }.map(wallType) ?? "A wall type no longer in this visit"
    }

    /// The room name, with its floor when the visit has rooms on more than one floor.
    public static func room(_ r: Record<RoomValues>, in d: VisitDraft) -> String {
        let floors = Set(d.floorplan.rooms.map(\.values.floorID))
        let name = r.values.name.nonEmpty ?? "Unnamed room"
        return floors.count > 1 ? "\(name) (\(r.values.floorID.label.lowercased()))" : name
    }

    /// "Tape check: front-left corner → front-right corner".
    public static func measurement(_ m: Record<MeasurementValues>) -> String {
        let kind = m.values.kind == .tapeCheck ? "Tape check" : m.values.kind.label
        let from = m.values.from.nonEmpty, to = m.values.to.nonEmpty
        if let from, let to { return "\(kind): \(from) → \(to)" }
        return kind
    }

    // MARK: checklist words

    public static func source(_ s: ChecklistFile.Source) -> String {
        switch s {
        case .standard: return "Standard checklist"
        case .planGen: return "Office questions"
        case .fable: return "Extra checklist items"
        }
    }

    /// Checklist section names as the engineer reads them ("Plan gen questions" is the data's name).
    public static func section(_ name: String) -> String {
        switch name {
        case "Plan gen questions": return "Office questions"
        default: return name
        }
    }

    /// Why extra checklist items are missing (instead of the code's message, which names an internal service).
    public static func extraItemsMissing(_ status: ChecklistFile.FableStatus) -> String? {
        switch status {
        case .ok: return nil
        case .failed: return "Extra checklist items for this project couldn't be downloaded. The standard checklist is complete."
        case .standin: return "Extra checklist items aren't available in this test build. The standard checklist is complete."
        }
    }

    // MARK: package field names

    static let fieldLabels: [String: String] = [
        "north_angle_deg": "North angle", "level_ft": "Level", "ceiling_height_ft": "Ceiling height",
        "floor_depth_in": "Floor depth", "roof_slope_in_per_ft": "Roof slope", "thickness_in": "Thickness",
        "includes_finishes": "Includes finishes", "stud_width_in": "Stud width", "stud_depth_in": "Stud depth",
        "wall_type_id": "Wall type", "height_ft": "Height", "bearing": "Bearing", "offset_ft": "Offset",
        "width_ft": "Width", "sill_height_ft": "Sill height", "nominal": "Nominal size", "width_in": "Actual width",
        "depth_in": "Actual depth", "plies": "Plies", "spacing_in": "Spacing", "span_ft": "Span",
        "direction": "Direction", "species_grade": "Species and grade", "condition": "Condition", "type": "Type",
        "footing_width_in": "Footing width", "footing_depth_in": "Footing depth",
        "stem_wall_height_in": "Stem wall height", "stem_wall_thickness_in": "Stem wall thickness",
        "crawl_space_height_in": "Crawl space height", "slab_thickness_in": "Slab thickness",
        "sill_plate_width_in": "Sill plate width", "sill_plate_depth_in": "Sill plate depth",
        "anchor_bolt_diameter_in": "Anchor bolt diameter", "anchor_bolt_spacing_in": "Anchor bolt spacing",
        "anchor_bolt_edge_distance_in": "Anchor bolt edge distance", "material": "Material",
        "label": "Stamp", "wall_id": "Wall", "plan_width_ft": "Width in plan", "plan_depth_ft": "Depth in plan",
        "height_above_roof_ft": "Height above the roof", "layers": "Layers", "roof_sheathing": "Roof sheathing",
        "drop_ft": "Drop", "over_distance_ft": "Taped distance", "distance_ft": "Distance", "length_ft": "Length",
        "plan_length_ft": "Plan length", "origin": "Origin", "x_axis": "x direction", "y_axis": "y direction",
        "exterior_wall_finish": "Outside wall finish", "plate_height_ft": "Plate height",
        "attic_clear_height_ft": "Attic clear height", "stud_spacing_in": "Stud spacing",
        "footing_bars": "Footing bars", "concrete_strength_psi": "Concrete strength",
        "concrete_strength_source": "Record the strength came from", "sill_species": "Sill plate species",
        "cripple_wall_height_in": "Cripple wall height",
        "exterior_grade_above_crawl_in": "Outside ground above the crawl space",
        "slab_moisture_barrier_visible": "Slab moisture barrier", "reinforced": "Reinforced",
        "anchored": "Anchored", "position": "Position", "stories": "Storeys", "footing_length_in": "Footing length",
        "serves": "What it serves", "affected_by_work": "Touched by the work", "support_kind": "What is under it",
    ]

    /// "north_angle_deg" → "North angle".
    public static func field(_ name: String) -> String {
        if let l = fieldLabels[name] { return l }
        var s = name
        for suffix in ["_in_per_ft", "_deg", "_psi", "_ft", "_in", "_id"] where s.hasSuffix(suffix) {
            s = String(s.dropLast(suffix.count)); break
        }
        s = s.replacingOccurrences(of: "_", with: " ")
        return s.prefix(1).uppercased() + s.dropFirst()
    }

    // MARK: messages

    /// A message from the review gate or a record check, with IDs and field names in words:
    /// "B-1: 'north_angle_deg' is null without a reason" → "Main house: North angle has no value and no reason …".
    public static func clean(_ message: String, in d: VisitDraft) -> String {
        // Messages that name internal services (UX-S12).
        if message == ErrorCode.fableFailed.userMessage { return extraItemsMissing(.failed) ?? message }
        if message == ErrorCode.fableStandin.userMessage { return extraItemsMissing(.standin) ?? message }
        var m = message
        m = m.replacingOccurrences(of: "Plan gen question", with: "Office question")
        m = m.replacingOccurrences(of: "plan gen", with: "the office")
        // Field names in quotes.
        m = replace(#"'([a-z][a-z0-9_]*)'"#, in: m) { field($0) }
        m = m.replacingOccurrences(of: " is null without a reason",
                                   with: " has no value and no reason: enter it, or tap \"Can't check\" and say why")
        m = m.replacingOccurrences(of: "has values but no method", with: "pick how the values were found")
        // IDs the visit knows: elements first, then photos and notes, then checklist items.
        let elements = d.allElementIDs
        let media = Set(d.photos.map(\.id) + d.notes.map(\.id))
        let items = Dictionary(d.checklist.map { ($0.id, $0.title) }, uniquingKeysWith: { a, _ in a })
        m = replace(#"\b(?:IMG_\d+|NOTE_\d+|[A-Z]{1,3}-\d+|first|second|third|basement|attic)\b"#, in: m) { id in
            if elements.contains(id) || media.contains(id) {
                if FloorID(rawValue: id) != nil, !d.floorplan.floors.contains(where: { $0.id == id }) { return id }
                return element(id, in: d)
            }
            if FloorID(rawValue: id) != nil { return id }
            if let t = items[id] { return "\"\(t)\"" }
            return id
        }
        // "Wall Kitchen – north wall, 12' 4"" reads badly: drop a leading kind word repeated by the name.
        m = m.replacingOccurrences(of: "Wall Wall ", with: "Wall ")
        return m
    }

    /// Regex replace with a closure over the first capture group (or the whole match).
    static func replace(_ pattern: String, in s: String, _ f: (String) -> String) -> String {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return s }
        let ns = s as NSString
        var out = ""
        var last = 0
        for match in re.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            let r = match.range
            out += ns.substring(with: NSRange(location: last, length: r.location - last))
            let groupRange = match.numberOfRanges > 1 && match.range(at: 1).location != NSNotFound ? match.range(at: 1) : r
            out += f(ns.substring(with: groupRange))
            last = r.location + r.length
        }
        out += ns.substring(from: last)
        return out
    }
}

// MARK: enum labels

extension OpeningKind {
    public var label: String {
        switch self { case .door: return "Door"; case .window: return "Window"; case .opening: return "Opening" }
    }
}

extension WallSide {
    public var label: String { self == .exterior ? "Outside wall" : "Inside wall" }
}

extension Condition {
    public var label: String {
        switch self { case .good: return "Good"; case .fair: return "Fair"; case .poor: return "Poor"; case .damaged: return "Damaged" }
    }
}

extension SheathingMaterial {
    public var label: String {
        switch self {
        case .none: return "None"
        case .diagonalBoards: return "Diagonal boards"
        case .horizontalBoards: return "Horizontal boards"
        case .plywood: return "Plywood"
        case .osb: return "OSB"
        case .letInBrace: return "Let-in brace"
        case .other: return "Other"
        }
    }
}

extension HardwareKind {
    public var label: String {
        switch self { case .holddown: return "Hold-down"; case .strap: return "Strap"; case .tie: return "Tie"; case .other: return "Other hardware" }
    }
}

extension ChimneyMaterial {
    public var label: String {
        switch self {
        case .brick: return "Brick"; case .block: return "Concrete block"; case .stone: return "Stone"
        case .concrete: return "Concrete"
        case .metalFlue: return "Metal flue"; case .other: return "Other"
        }
    }
}

extension ExteriorWallFinish {
    public var label: String {
        switch self {
        case .stucco: return "Stucco"
        case .brittleOther: return "Other brittle (brick veneer, stone)"
        case .flexible: return "Flexible (siding, panel)"
        }
    }
}

extension FootingBars {
    public var label: String {
        switch self {
        case .none: return "None"
        case .oneNo4TopAndBottom: return "1 #4 top and bottom"
        case .twoNo4TopAndBottom: return "2 #4 top and bottom"
        }
    }
}

extension SillSpecies {
    public var label: String {
        switch self { case .dfL: return "DF-L"; case .hemFir: return "Hem-Fir"; case .other: return "Other" }
    }
}

extension ChimneyPosition {
    public var label: String { self == .exteriorWall ? "On an outside wall" : "Inside the house" }
}

extension RoofSheathing {
    /// The choices a form offers. "Can't tell" is not one of them: tap "Can't check" and give a reason instead
    /// (`unknown` stays readable for packages written before round 3).
    public static let formChoices: [RoofSheathing] = [.plywood, .osb, .boards, .skipBoards]
}

extension RoofingMaterial {
    public var label: String {
        switch self {
        case .asphaltShingle: return "Asphalt shingle"
        case .tileClay: return "Clay tile"
        case .tileConcrete: return "Concrete tile"
        case .metal: return "Metal"
        case .woodShake: return "Wood shake"
        case .builtUp: return "Built-up (flat roof)"
        case .other: return "Other"
        }
    }
}

extension RoofSheathing {
    public var label: String {
        switch self {
        case .skipBoards: return "Skip boards (gaps between)"
        case .plywood: return "Plywood"
        case .osb: return "OSB"
        case .boards: return "Solid boards"
        case .unknown: return "Can't tell"
        }
    }
}

extension PropertyLineSide {
    public var label: String {
        switch self { case .front: return "Front"; case .rear: return "Back"; case .left: return "Left"; case .right: return "Right" }
    }
}

extension CaptureModels.Method {
    /// Short form for a small menu or a summary line.
    public var shortLabel: String {
        switch self { case .measured: return "Measured"; case .scan: return "Scan"; case .seen: return "Seen"; case .estimated: return "Estimated" }
    }
}

extension Direction {
    /// "Along x", "Along y", "45° from x".
    public var label: String {
        switch self {
        case .x: return "Along x"
        case .y: return "Along y"
        case .degrees(let d): return "\(fmt(d) ?? "0")° from x"
        }
    }
}
