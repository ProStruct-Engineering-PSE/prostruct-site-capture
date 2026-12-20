import CaptureModels
import FloorPlan
import Foundation

// Framing on the plan (round 3, Part D1): what the "Framing on the plan" screen does, without the screen.
//
// Nothing is entered twice:
// - a run places an EXISTING member record; size and spacing are edited only in the member's own form;
// - the direction set on the plan (arrow buttons or two taps) is written to the member, the one place it lives;
// - a bearing wall is the scanned wall itself: marking it goes through the wall's own form, and the run only says
//   "this wall" (no second geometry).

public enum FramingPlacement {
    /// Where the engineer put a member.
    public enum Place: Equatable, Sendable {
        /// A scanned room: its outline is copied from the plan as it is now.
        case room(String)
        /// A room drawn on the sketch.
        case sketchRoom(String)
        /// A dragged rectangle (two opposite corners).
        case rectangle(PlanPoint, PlanPoint)
        case line(PlanPoint, PlanPoint)
        case point(PlanPoint)
        /// "Position unknown", with the reason.
        case unknown(reason: String)
    }

    /// One-tap reasons for "Position unknown".
    public static let unknownReasons = ["Can't tell where it bears", "Hidden by finishes", "No access to see it"]
    /// The words on the button that marks a scanned wall as bearing. FR-4: only walls confirmed on site.
    public static let confirmBearingTitle = "Confirmed bearing on site"
    /// On the sketch screen, always.
    public static let sketchNotice = "Sketch, not to scale. 1 square = 1 ft. Left to right is the building's first direction from Building setup."
    public static let cardTitle = "Framing on the plan"

    static func fail(_ message: String) -> FormErrors { FormErrors([FormProblem(field: "", message: message)]) }

    // MARK: placing

    /// Place a member on a floor's plan. Returns the run's ID. A member whose only run says "position unknown"
    /// gets that run replaced; `replacing` moves a run that already has a position.
    @discardableResult
    public static func place(memberID: String, buildingID: String, floor: FloorID, at place: Place, saver: FormSaver,
                             replacing: String? = nil) throws -> String {
        let d = saver.writer.draft
        guard let member = d.structure.members.first(where: { $0.id == memberID }) else {
            throw fail("This member is no longer in the visit.")
        }
        guard let kind = FramingKind(memberType: member.values.type) else {
            throw fail("Studs are part of a wall and are not placed on the plan.")
        }
        let frame = FramingRules.frame(buildingID: buildingID, floor: floor, in: d)
        var roomID: String?, sketchRoomID: String?, points: [PlanPoint]?, reason: String?
        switch (place, kind.shape) {
        case (.room(let id), .area):
            guard frame == .floorplan, d.floorplan.rooms.contains(where: { $0.id == id && $0.values.floorID == floor }) else {
                throw fail("That room is not on this floor's plan.")
            }
            guard let outline = FramingGeometry.outline(ofRoom: id, in: d.floorplan) else {
                throw fail("This room's walls don't close on the plan. Drag across the area instead.")
            }
            roomID = id; points = outline
        case (.sketchRoom(let id), .area):
            guard frame == .sketch, let room = d.sketches.first(where: { $0.id == id }),
                  room.values.floorID == floor, room.values.buildingID == buildingID else {
                throw fail("That sketch room is not on this floor.")
            }
            sketchRoomID = id; points = room.values.points
        case (.rectangle(let a, let b), .area):
            guard let r = FramingGeometry.rectangle(a, b) else { throw fail("Drag a bigger area.") }
            points = r
        case (.line(let a, let b), .line):
            let pts = [FramingGeometry.stored(a), FramingGeometry.stored(b)]
            guard hypot(b.xFt - a.xFt, b.yFt - a.yFt) >= FramingGeometry.minTapDistanceFt, pts[0] != pts[1] else {
                throw fail("The two ends are in the same place. Drag a longer line.")
            }
            points = pts
        case (.point(let p), .point):
            points = [FramingGeometry.stored(p)]
        case (.unknown(let why), _):
            guard ReasonText.isValid(why) else { throw fail("Say why (at least 3 letters).") }
            reason = ReasonText.clean(why)
        default:
            throw fail("\(member.values.type.label): place it as \(shapeWords(kind.shape)).")
        }
        // Round 3 review: a position that is not a number (or is infinite) is never saved.
        if let pts = points, pts.contains(where: { !$0.xFt.isFinite || !$0.yFt.isFinite }) {
            throw fail("That spot is not on the plan. Tap the plan again.")
        }
        let mine = d.runs.filter { $0.values.memberID == memberID }
        if reason != nil, mine.contains(where: { $0.values.points != nil && $0.id != replacing }) {
            throw fail("This is already placed on the plan. Delete that placement first.")
        }
        // A "position unknown" run is replaced by the first real placement (and the other way round).
        let id = replacing ?? mine.first { $0.values.points == nil }?.id ?? FramingRules.nextRunID(d)
        let values = FramingRunValues(kind: kind, memberID: memberID, buildingID: buildingID, floorID: floor,
                                      roomID: roomID, sketchRoomID: sketchRoomID, points: points, frame: frame)
        let stamp = saver.stamp
        let evidence = Evidence(method: points == nil ? nil : (frame == .sketch ? .estimated : .seen),
                                recordedBy: stamp.by, recordedAt: stamp.at,
                                nullReasons: reason.map { ["points": $0] } ?? [:])
        try saver.writer.apply(.upsertFramingRun(Record(id: id, values: values, evidence: evidence)))
        CaptureEvents.record(.captureFramingPlaced, ["visit_id": d.visitID, "run_id": id, "kind": kind.rawValue,
                                                     "frame": frame.rawValue, "placed": points == nil ? "unknown" : "yes"])
        return id
    }

    static func shapeWords(_ s: FramingShape) -> String {
        switch s {
        case .area: return "an area (tap a room or drag across it)"
        case .line: return "a line (drag from one end to the other)"
        case .point: return "a point (tap where it stands)"
        }
    }

    /// Every placeable member that has no run yet gets one that says "Not placed on the plan". Only when the
    /// engineer asks for it; otherwise such members simply have no run. Returns how many were written.
    @discardableResult
    public static func markRestNotPlaced(buildingID: String, saver: FormSaver) throws -> Int {
        let d = saver.writer.draft
        let rest = FramingPlanChecks.notPlaced(d)
        let floors = d.floorplan.floors.filter { $0.values.buildingID == buildingID }.compactMap { FloorID(rawValue: $0.id) }
        for m in rest {
            // No position, so the run is filed under the member's own floor (or the building's first floor).
            guard let floor = floors.contains(m.values.floorID) ? m.values.floorID : floors.first else {
                throw fail("Add the floor in Building first.")
            }
            try place(memberID: m.id, buildingID: buildingID, floor: floor,
                      at: .unknown(reason: FramingRules.notPlacedReason), saver: saver)
        }
        return rest.count
    }

    // MARK: direction (lives on the member)

    /// Write the direction to the member record: the one place a direction is stored. Nothing is written when it is
    /// already that direction, so a value carried from an earlier visit keeps who recorded it and when.
    public static func setDirection(memberID: String, to direction: Direction, saver: FormSaver) throws {
        guard var m = saver.writer.draft.structure.members.first(where: { $0.id == memberID }) else {
            throw fail("This member is no longer in the visit.")
        }
        guard m.values.type != .post else { throw fail("A post stands upright: it has no direction on the plan.") }
        guard m.values.direction != direction else { return }
        m.values.direction = direction
        m.evidence.nullReasons["direction"] = nil
        if m.evidence.method == nil { m.evidence.method = .seen }
        if m.evidence.methodByField["direction"] == m.evidence.method { m.evidence.methodByField["direction"] = nil }
        let stamp = saver.stamp
        try saver.writer.apply(.upsertMember(m.editedNow(by: stamp.by, at: stamp.at)))
        try AutoProgress.apply(saver.writer)
    }

    // MARK: bearing walls

    /// The engineer tapped "Confirmed bearing on site" on a scanned wall: the wall is marked bearing through its own
    /// form (the existing way), and the run that puts it on the framing plan follows (`syncBearingRun`).
    @discardableResult
    public static func confirmBearing(wallID: String, saver: FormSaver) throws -> String {
        let d = saver.writer.draft
        guard let wall = d.floorplan.walls.first(where: { $0.id == wallID }) else { throw fail("This wall is no longer on the plan.") }
        if wall.values.bearing != true {
            var form = WallForm(editing: wall, wallTypes: d.floorplan.wallTypes)
            form.bearing = .confirmedBearing
            try saver.save(form, itemIDs: ["FR-4"])
        } else {
            try syncBearingRun(wall, saver: saver)
        }
        guard let run = saver.writer.draft.runs.first(where: { $0.values.wallID == wallID }) else {
            throw fail("The wall could not be marked as bearing.")
        }
        return run.id
    }

    /// Keep the framing plan in step with a wall's `bearing`: true = one run that names the wall (no points: the wall
    /// holds the position); anything else = no run. Called after every wall form save. (Taking the run away is also
    /// part of the wall change itself, `VisitChange.upsertWall`, so a rescan can't leave one behind either.)
    static func syncBearingRun(_ wall: Record<WallValues>, saver: FormSaver) throws {
        let d = saver.writer.draft
        let existing = d.runs.filter { $0.values.wallID == wall.id }
        if wall.values.bearing == true {
            guard existing.isEmpty else { return }
            let stamp = saver.stamp
            let v = FramingRunValues(kind: .bearingWall, memberID: nil, wallID: wall.id, buildingID: wall.values.buildingID,
                                     floorID: wall.values.floorID, points: nil, frame: .floorplan)
            let id = FramingRules.nextRunID(d)
            try saver.writer.apply(.upsertFramingRun(Record(id: id, values: v,
                                                            evidence: Evidence(method: nil, recordedBy: stamp.by, recordedAt: stamp.at))))
            CaptureEvents.record(.captureFramingPlaced, ["visit_id": d.visitID, "run_id": id, "kind": FramingKind.bearingWall.rawValue,
                                                         "frame": FramingFrame.floorplan.rawValue, "placed": "wall"])
        } else {
            for r in existing { try remove(runID: r.id, writer: saver.writer) }
        }
    }

    /// A bearing wall on a floor with no scan: a line on the sketch. No wall record exists to name, so `wall_id` is
    /// null with the reason.
    @discardableResult
    public static func sketchBearingWall(buildingID: String, floor: FloorID, from a: PlanPoint, to b: PlanPoint,
                                         saver: FormSaver) throws -> String {
        let d = saver.writer.draft
        guard FramingRules.frame(buildingID: buildingID, floor: floor, in: d) == .sketch else {
            throw fail("This floor is scanned: tap the wall itself.")
        }
        guard [a, b].allSatisfy({ $0.xFt.isFinite && $0.yFt.isFinite }) else {
            throw fail("That spot is not on the plan. Tap the plan again.")
        }
        let pts = [FramingGeometry.stored(a), FramingGeometry.stored(b)]
        guard hypot(b.xFt - a.xFt, b.yFt - a.yFt) >= FramingGeometry.minTapDistanceFt, pts[0] != pts[1] else {
            throw fail("The two ends are in the same place. Drag a longer line.")
        }
        let stamp = saver.stamp
        let id = FramingRules.nextRunID(d)
        let v = FramingRunValues(kind: .bearingWall, memberID: nil, buildingID: buildingID, floorID: floor, points: pts,
                                 frame: .sketch)
        let e = Evidence(method: .estimated, recordedBy: stamp.by, recordedAt: stamp.at,
                         nullReasons: ["wall_id": FramingRules.noScannedWallReason])
        try saver.writer.apply(.upsertFramingRun(Record(id: id, values: v, evidence: e)))
        CaptureEvents.record(.captureFramingPlaced, ["visit_id": d.visitID, "run_id": id, "kind": FramingKind.bearingWall.rawValue,
                                                     "frame": FramingFrame.sketch.rawValue, "placed": "yes"])
        return id
    }

    // MARK: the sketch

    /// A room rectangle dragged on the sketch grid.
    @discardableResult
    public static func addSketchRoom(name: String, buildingID: String, floor: FloorID, from a: PlanPoint, to b: PlanPoint,
                                     saver: FormSaver) throws -> String {
        let d = saver.writer.draft
        guard FramingRules.frame(buildingID: buildingID, floor: floor, in: d) == .sketch else {
            throw fail("This floor is scanned: its rooms come from the scan.")
        }
        guard let clean = name.nonEmpty, clean.count >= 2 else { throw fail("Give the room a name.") }
        guard [a, b].allSatisfy({ $0.xFt.isFinite && $0.yFt.isFinite }) else {
            throw fail("That spot is not on the plan. Tap the plan again.")
        }
        guard let pts = FramingGeometry.rectangle(a, b) else { throw fail("Drag a bigger room.") }
        let stamp = saver.stamp
        let id = FramingRules.nextSketchRoomID(d)
        let v = SketchRoomValues(name: clean, buildingID: buildingID, floorID: floor, points: pts)
        try saver.writer.apply(.upsertSketchRoom(Record(id: id, values: v,
                                                        evidence: Evidence(method: .estimated, recordedBy: stamp.by, recordedAt: stamp.at))))
        return id
    }

    /// Does this floor hold a sketch although it has since been scanned? (Then sealing is blocked until it is removed.)
    public static func hasStaleSketch(buildingID: String, floor: FloorID, in d: VisitDraft) -> Bool {
        guard FramingRules.frame(buildingID: buildingID, floor: floor, in: d) == .floorplan else { return false }
        return d.runs.contains { $0.values.buildingID == buildingID && $0.values.floorID == floor && $0.values.frame == .sketch }
            || d.sketches.contains { $0.values.buildingID == buildingID && $0.values.floorID == floor }
    }

    /// Remove everything sketched on a floor (after the floor was scanned: the sketch can't be mixed with the scan).
    /// The members themselves stay; they can be placed again on the scanned plan.
    public static func removeSketch(buildingID: String, floor: FloorID, writer: VisitWriter) throws {
        for r in writer.draft.runs where r.values.buildingID == buildingID && r.values.floorID == floor && r.values.frame == .sketch {
            try remove(runID: r.id, writer: writer)
        }
        for s in writer.draft.sketches where s.values.buildingID == buildingID && s.values.floorID == floor {
            try writer.apply(.removeSketchRoom(id: s.id))
        }
    }

    // MARK: changing what is placed

    public static func remove(runID: String, writer: VisitWriter) throws {
        guard writer.draft.runs.contains(where: { $0.id == runID }) else { return }
        try writer.apply(.removeFramingRun(id: runID))
        CaptureEvents.record(.captureFramingRemoved, ["visit_id": writer.draft.visitID, "run_id": runID])
    }

    /// D-R3-3: the engineer looked at a run flagged after a rescan or re-alignment and keeps it where it is.
    public static let keepButton = "Keep it where it is"
    public static func keepWhereItIs(runID: String, writer: VisitWriter) throws {
        guard writer.draft.runs.contains(where: { $0.id == runID }) else { return }
        try writer.apply(try FramingPlanChecks.keep(runID: runID, in: writer.draft))
    }

    /// The engineer looked at a run the review flagged and chose the room's outline as it is now.
    public static func useRoomOutlineNow(runID: String, saver: FormSaver) throws {
        let d = saver.writer.draft
        guard let run = d.runs.first(where: { $0.id == runID }), let room = run.values.roomID, let member = run.values.memberID else {
            throw fail("This placement is not tied to a room any more. Delete it and place it again.")
        }
        try place(memberID: member, buildingID: run.values.buildingID, floor: run.values.floorID, at: .room(room),
                  saver: saver, replacing: runID)
    }

    // MARK: what the screen shows

    /// What is under a tap, so the screen can offer the right choices.
    public struct TapOptions: Equatable, Sendable {
        public var frame: FramingFrame
        /// Runs already there (posts and lines near the tap first, then areas that contain it).
        public var existing: [String]
        /// The scanned room under the tap, when its walls close.
        public var roomID: String?
        public var sketchRoomID: String?
        /// The scanned wall near the tap.
        public var wallID: String?
        /// That wall is already marked bearing AND already on the framing plan (it has its run). A wall marked
        /// bearing that has no run yet (an older visit, or a correction of an older package) is still offered.
        public var wallIsBearing: Bool
    }

    public static func options(at p: PlanPoint, buildingID: String, floor: FloorID, in d: VisitDraft,
                               within: Double = FramingDrawing.pickDistanceFt) -> TapOptions {
        let frame = FramingRules.frame(buildingID: buildingID, floor: floor, in: d)
        let marks = FramingDrawing.marks(buildingID: buildingID, floor: floor, in: d)
        var o = TapOptions(frame: frame, existing: FramingDrawing.runs(at: p, marks: marks, within: within),
                           roomID: nil, sketchRoomID: nil, wallID: nil, wallIsBearing: false)
        if frame == .floorplan {
            o.roomID = FramingGeometry.room(at: p, floor: floor, in: d.floorplan)
            o.wallID = FramingGeometry.wall(near: p, buildingID: buildingID, floor: floor, in: d.floorplan, within: within)
            o.wallIsBearing = o.wallID.flatMap { id in d.floorplan.walls.first { $0.id == id }?.values.bearing } == true
                && d.runs.contains { $0.values.kind == .bearingWall && $0.values.wallID == o.wallID }
        } else {
            o.sketchRoomID = d.sketches
                .filter { $0.values.buildingID == buildingID && $0.values.floorID == floor && FramingGeometry.contains($0.values.points, p) }
                .min { FramingGeometry.area($0.values.points) < FramingGeometry.area($1.values.points) }?.id
        }
        return o
    }

    /// The kinds a gesture can place: a tap gives areas "by room" and a post; a drag gives lines and dragged areas.
    public static func kinds(forDrag drag: Bool, options o: TapOptions) -> [FramingKind] {
        if drag {
            return [.joists, .ceilingJoists, .rafters, .beam, .girder, .header] + (o.frame == .sketch ? [.bearingWall] : [])
        }
        let areas: [FramingKind] = o.roomID != nil || o.sketchRoomID != nil ? [.joists, .ceilingJoists, .rafters] : []
        return areas + [.post] + (o.frame == .floorplan && o.wallID != nil && !o.wallIsBearing ? [.bearingWall] : [])
    }

    /// Where a gesture puts a member of this kind: a tap in a room is that room's area, a tap is a post's point, a
    /// drag is a line or the rectangle between its two corners. Nil when the gesture can't place that kind (a tap
    /// can't be a beam; a tap outside every room can't be joists).
    public static func place(for kind: FramingKind, start: PlanPoint, end: PlanPoint?, options o: TapOptions) -> Place? {
        switch (kind.shape, end) {
        case (.area, nil): return o.roomID.map(Place.room) ?? o.sketchRoomID.map(Place.sketchRoom)
        case (.area, let b?): return .rectangle(start, b)
        case (.line, let b?): return kind == .bearingWall ? nil : .line(start, b)
        case (.point, nil): return .point(start)
        default: return nil
        }
    }

    /// Recorded members of the kind's type: the ones not placed yet first. (A member can be placed more than once,
    /// e.g. the same joists over two rooms.)
    public static func candidates(_ kind: FramingKind, in d: VisitDraft) -> [Record<MemberValues>] {
        guard let type = kind.memberType else { return [] }
        let placed = Set(d.runs.compactMap(\.values.memberID))
        let all = d.structure.members.filter { $0.values.type == type }
        return all.filter { !placed.contains($0.id) } + all.filter { placed.contains($0.id) }
    }

    /// "Floor joist, Over the kitchen · 2x8 @ 16"" for a member; never its ID.
    public static func title(member m: Record<MemberValues>, in d: VisitDraft) -> String {
        "\(DisplayNames.element(m.id, in: d)) · \(FramingDrawing.label(m.values))"
    }

    /// One line for a placed run.
    public static func title(run r: Record<FramingRunValues>, in d: VisitDraft) -> String {
        if r.values.kind == .bearingWall {
            return r.values.wallID.map { "Bearing wall: \(DisplayNames.wall($0, in: d))" } ?? "Bearing wall (sketched)"
        }
        guard let m = r.values.memberID.flatMap({ id in d.structure.members.first { $0.id == id } }) else {
            return r.values.kind.label
        }
        return title(member: m, in: d)
    }

    /// The line under a run's title: what is still open about it.
    public static func detail(run r: Record<FramingRunValues>, in d: VisitDraft) -> String? {
        if let why = FramingPlanChecks.toCheck(d).first(where: { $0.runID == r.id })?.why { return why }
        if r.values.points == nil, let why = r.evidence.nullReasons["points"] { return "Position unknown: \(why)" }
        if r.values.shape != .point, r.values.kind != .bearingWall,
           let m = r.values.memberID.flatMap({ id in d.structure.members.first { $0.id == id } }) {
            return m.values.direction.map { "Runs \(directionWords($0))" } ?? "Which way it runs is not set"
        }
        return nil
    }

    public static func directionWords(_ dir: Direction) -> String {
        // Plain words on the plan (round 3 review); the stored direction is unchanged.
        let w = PlanDirectionWords.words(dir)
        return w.prefix(1).lowercased() + w.dropFirst()
    }

    /// The building and floors that can hold framing, in order.
    public static func floors(_ d: VisitDraft) -> [(buildingID: String, floor: FloorID)] {
        d.floorplan.buildings.flatMap { b in b.values.floorIDs.map { (buildingID: b.id, floor: $0) } }
    }

    /// Every point this floor's plan has to show (walls, placed runs, the sketch), for fitting it into the view.
    /// A floor with no scan gets the empty sketch grid's corners too, so there is always something to tap on.
    public static func extent(buildingID: String, floor: FloorID, in d: VisitDraft) -> [PlanPoint] {
        var pts = d.floorplan.walls.filter { $0.values.buildingID == buildingID && $0.values.floorID == floor }
            .flatMap { [$0.values.start, $0.values.end] }
        pts += d.runs.filter { $0.values.buildingID == buildingID && $0.values.floorID == floor }.flatMap { $0.values.points ?? [] }
        pts += d.sketches.filter { $0.values.buildingID == buildingID && $0.values.floorID == floor }.flatMap(\.values.points)
        if FramingRules.frame(buildingID: buildingID, floor: floor, in: d) == .sketch {
            pts += [PlanPoint(xFt: 0, yFt: 0), PlanPoint(xFt: FramingGeometry.sketchWidthFt, yFt: FramingGeometry.sketchHeightFt)]
        }
        return pts
    }

    /// The member the engineer just added through the member form: the one of this type that was not there before.
    public static func newMember(of type: MemberType, notIn before: Set<String>, in d: VisitDraft) -> String? {
        d.structure.members.last { $0.values.type == type && !before.contains($0.id) }?.id
    }

    /// The runs listed under a floor's plan: everything filed on that floor, placed or "position unknown".
    public static func runs(buildingID: String, floor: FloorID, in d: VisitDraft) -> [Record<FramingRunValues>] {
        d.runs.filter { $0.values.buildingID == buildingID && $0.values.floorID == floor }
    }

    /// Placeable members, and how many of them have at least one run.
    /// Members drawn on the plan (at least one run with a position), members the engineer marked "not placed on the
    /// plan" (runs with no position only), and all members that can be placed. A "not placed" mark is an answer, not
    /// a placement (round 3 review).
    public static func progress(_ d: VisitDraft) -> (placed: Int, total: Int, markedNotPlaced: Int) {
        let members = d.structure.members.filter { FramingKind(memberType: $0.values.type) != nil }
        var placed = 0, marked = 0
        for m in members {
            let runs = d.runs.filter { $0.values.memberID == m.id }
            if runs.contains(where: { $0.values.points != nil }) { placed += 1 } else if !runs.isEmpty { marked += 1 }
        }
        return (placed, members.count, marked)
    }

    // MARK: the card and the review

    /// The card on the Structure step. Never required: placing is optional in this round (D-FP-6).
    static func card(_ d: VisitDraft) -> StepTask {
        let p = progress(d)
        let check = FramingPlanChecks.toCheck(d).count
        var status: StepTask.Status = .todo
        if check > 0 { status = .partly("\(check) to check: the plan changed") }
        else if p.total > 0, p.placed == p.total { status = .done }
        else if p.markedNotPlaced > 0 { status = .partly("\(p.markedNotPlaced) not placed") }
        else if p.placed > 0 { status = .partly("\(p.placed) of \(p.total) placed") }
        var detail = p.total == 0 ? "Show where each joist, beam and post is" : "\(p.placed) of \(p.total) placed"
        if p.markedNotPlaced > 0 { detail += ", \(p.markedNotPlaced) marked not placed" }
        return StepTasks.task("framingplan", cardTitle, detail,
                              icon: "square.dashed.inset.filled", items: [], action: .framingPlan,
                              button: p.placed == 0 && p.markedNotPlaced == 0 ? "Open" : "Edit",
                              blocked: d.floorplan.buildings.isEmpty ? "Set up the building first." : nil,
                              status: status, required: false, in: d)
    }

    /// Soft lines for the review (never block finishing).
    public static func reviewWarnings(_ d: VisitDraft) -> [String] {
        var out: [String] = []
        let rest = FramingPlanChecks.notPlaced(d)
        if !rest.isEmpty {
            out.append("Framing not placed on the plan: \(rest.count) ("
                + rest.map { DisplayNames.element($0.id, in: d) }.joined(separator: "; ") + "). Optional: Structure, \(cardTitle).")
        }
        let check = FramingPlanChecks.toCheck(d)
        if !check.isEmpty {
            out.append("Framing to check, the plan changed since it was placed: \(check.count). Open Structure, \(cardTitle).")
        }
        return out
    }

    /// What blocks finishing: a sketch on a floor that was scanned afterwards (in plain words), then any other
    /// rule the package would break.
    public static func reviewBlockers(_ d: VisitDraft) -> [String] {
        var out: [String] = []
        var stale = false
        for f in floors(d) where hasStaleSketch(buildingID: f.buildingID, floor: f.floor, in: d) {
            stale = true
            out.append("\(f.floor.label) was scanned after framing was sketched on it. Open Structure, \(cardTitle), "
                + "and tap Remove the sketch.")
        }
        return stale ? out : FramingRules.problems(d)
    }
}

extension FramingKind {
    public var label: String {
        switch self {
        case .joists: return "Joists"
        case .ceilingJoists: return "Ceiling joists"
        case .rafters: return "Rafters"
        case .beam: return "Beam"
        case .girder: return "Girder"
        case .header: return "Header"
        case .post: return "Post"
        case .bearingWall: return "Bearing wall"
        }
    }
}

extension ReviewOutcome {
    /// This outcome plus the framing-plan lines: warnings for what is not placed or needs a look, blockers only for
    /// what the package could not hold.
    func addingFramingChecks(_ d: VisitDraft) -> ReviewOutcome {
        let warn = FramingPlacement.reviewWarnings(d).filter { !warnings.contains($0) }
        let block = FramingPlacement.reviewBlockers(d).filter { !blocking.contains($0) }
        guard !warn.isEmpty || !block.isEmpty else { return self }
        var t = targets
        for m in block { t[m] = ReviewTarget(step: .structure) }
        return ReviewOutcome(canSeal: canSeal && block.isEmpty, blocking: blocking + block, warnings: warnings + warn,
                             targets: t)
    }
}
