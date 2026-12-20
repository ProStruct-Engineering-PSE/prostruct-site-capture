import CaptureModels
import Foundation

// B-09: the capture bookkeeping the package does not hold, journaled in the visit (`VisitDraft.captureState`, sent
// with `VisitChange.setCaptureState`) so a crash can't separate it from the plan it produced. Never written into the
// package. Holds: each room's plain scan values and frame, rooms waiting for alignment, each building's reference
// frame and origin, frame alignments, which RoomPlan surfaces made which element, and the two wall end points of each
// tape check (so tape checks are recomputed after every re-merge). Since the first device test also: open-space parts
// and overlap answers (A2), gap and possible-furniture answers (A3), whether the origin is confirmed (A4) and walls whose
// side the engineer set (A5).

/// The two wall end points a tape check was taped between.
public struct TapeCheckPoints: Codable, Equatable, Sendable {
    public var from: WallPoint
    public var to: WallPoint
    public init(from: WallPoint, to: WallPoint) { self.from = from; self.to = to }
}

public struct CaptureState: Codable, Equatable, Sendable {
    /// Bumped if the layout changes; an unknown version is refused rather than misread.
    public static let currentVersion = 1

    public struct Building: Codable, Equatable, Sendable {
        /// The frame the origin is given in (the first session that scanned a room of this building).
        public var referenceFrame: String
        /// nil until the first merge picks the default (longest wall) or the engineer picks one.
        public var origin: OriginChoice?
        /// A4: true while the origin was picked automatically, or moved and not yet confirmed by the engineer
        /// (`CapturePlanner.confirmOrigin`). Sealing is blocked while it is true.
        public var originProvisional: Bool
        /// A4: the words planned in building setup, kept when the plan had to use another corner.
        public var plannedWords: OriginWords?
        /// A4: the building record's words the numbers were confirmed against. If the record's words change later,
        /// the origin must be confirmed again.
        public var confirmedWords: OriginWords?
        public init(referenceFrame: String, origin: OriginChoice? = nil, originProvisional: Bool = false,
                    plannedWords: OriginWords? = nil, confirmedWords: OriginWords? = nil) {
            self.referenceFrame = referenceFrame; self.origin = origin; self.originProvisional = originProvisional
            self.plannedWords = plannedWords; self.confirmedWords = confirmedWords
        }

        enum CodingKeys: String, CodingKey {
            case referenceFrame, origin, originProvisional, plannedWords, confirmedWords
        }

        /// Fields added after the first device test are read with defaults, so a visit saved before keeps loading.
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            referenceFrame = try c.decode(String.self, forKey: .referenceFrame)
            origin = try c.decodeIfPresent(OriginChoice.self, forKey: .origin)
            // An origin saved before this flag existed was never confirmed against the building setup words.
            originProvisional = try c.decodeIfPresent(Bool.self, forKey: .originProvisional) ?? (origin != nil)
            plannedWords = try c.decodeIfPresent(OriginWords.self, forKey: .plannedWords)
            confirmedWords = try c.decodeIfPresent(OriginWords.self, forKey: .confirmedWords)
        }
    }

    public var version: Int
    public var buildings: [String: Building]
    /// Frame -> transform into its building's reference frame.
    public var frameTransforms: [String: Transform2D]
    /// Room ID -> plain scan values (positions in the room's own frame). These rooms are on the plan.
    public var rooms: [String: ScannedRoom]
    /// Room ID -> a scan in a frame not aligned yet. Until aligned, the room's previous scan (if any) stays on the plan.
    public var pendingRooms: [String: ScannedRoom]
    /// Room ID -> building ID.
    public var roomBuildings: [String: String]
    public var sources: ScanSourceMap
    /// Measurement ID -> where the tape check was taped.
    public var tapeChecks: [String: TapeCheckPoints]
    /// A2: an open space scanned in more than one scan. Scan room ID -> the room record it is folded into.
    public var openSpaceParts: [String: String]
    /// A2: pairs of overlapping rooms the engineer said are really separate rooms ("R-1|R-2"), not asked again.
    public var separateRooms: [String]
    /// A3: the engineer's answer for each gap in a room outline (by `RoomGap.key`).
    public var gapDecisions: [String: GapDecision]
    /// A3: keep or remove, for each possible furniture piece (by RoomPlan surface identifier).
    public var stubDecisions: [String: StubDecision]
    /// A5: walls whose side the engineer set (wall ID -> side). No merge changes these.
    public var engineerSides: [String: WallSide]
    /// D-R3-3: framing runs to check because their floor was scanned again or re-aligned after they were placed.
    /// Run ID -> the run's points when it was flagged. A run leaves the list when the engineer keeps it
    /// (`FramingPlanChecks.keep`), moves it (its points differ) or deletes it. Never written into the package.
    public var framingRecheck: [String: [PlanPoint]]
    /// v2 (V-03): RoomPlan session frame ("session:<uuid>") -> its scan frame ID in scan_frames.json ("SF-n").
    /// Managed by Capture3D's `RoomPlanFrames`; empty in a v1 visit.
    public var roomPlanFrames: [String: String]

    public init() {
        version = Self.currentVersion; buildings = [:]; frameTransforms = [:]; rooms = [:]; pendingRooms = [:]
        roomBuildings = [:]; sources = ScanSourceMap(); tapeChecks = [:]
        openSpaceParts = [:]; separateRooms = []; gapDecisions = [:]; stubDecisions = [:]; engineerSides = [:]
        framingRecheck = [:]
        roomPlanFrames = [:]
    }

    enum CodingKeys: String, CodingKey {
        case version, buildings, frameTransforms, rooms, pendingRooms, roomBuildings, sources, tapeChecks
        case openSpaceParts, separateRooms, gapDecisions, stubDecisions, engineerSides, framingRecheck, roomPlanFrames
    }

    /// Fields added after the first device test are read with defaults, so a visit saved before keeps loading.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decode(Int.self, forKey: .version)
        buildings = try c.decode([String: Building].self, forKey: .buildings)
        frameTransforms = try c.decode([String: Transform2D].self, forKey: .frameTransforms)
        rooms = try c.decode([String: ScannedRoom].self, forKey: .rooms)
        pendingRooms = try c.decode([String: ScannedRoom].self, forKey: .pendingRooms)
        roomBuildings = try c.decode([String: String].self, forKey: .roomBuildings)
        sources = try c.decode(ScanSourceMap.self, forKey: .sources)
        tapeChecks = try c.decode([String: TapeCheckPoints].self, forKey: .tapeChecks)
        openSpaceParts = try c.decodeIfPresent([String: String].self, forKey: .openSpaceParts) ?? [:]
        separateRooms = try c.decodeIfPresent([String].self, forKey: .separateRooms) ?? []
        gapDecisions = try c.decodeIfPresent([String: GapDecision].self, forKey: .gapDecisions) ?? [:]
        stubDecisions = try c.decodeIfPresent([String: StubDecision].self, forKey: .stubDecisions) ?? [:]
        engineerSides = try c.decodeIfPresent([String: WallSide].self, forKey: .engineerSides) ?? [:]
        framingRecheck = try c.decodeIfPresent([String: [PlanPoint]].self, forKey: .framingRecheck) ?? [:]
        roomPlanFrames = try c.decodeIfPresent([String: String].self, forKey: .roomPlanFrames) ?? [:]
    }

    /// D-R3-3: flag every post, line and dragged area placed on these floors of the building's scanned plan.
    /// Areas placed by tapping a room are not listed: their outline is compared with the room's (`toCheck`).
    mutating func flagFraming(buildingID: String, floors: Set<FloorID>, in d: VisitDraft) {
        for r in d.runs where r.values.buildingID == buildingID && floors.contains(r.values.floorID)
            && r.values.frame == .floorplan && r.values.kind != .bearingWall
            && !(r.values.shape == .area && r.values.roomID != nil) {
            guard let pts = r.values.points, !pts.isEmpty else { continue }
            framingRecheck[r.id] = pts
        }
    }

    public enum StateError: Error, Equatable, Sendable {
        case unknownVersion(Int)
        case unreadable
    }

    /// The state saved in a visit, or an empty state if none was saved yet.
    public static func load(from draft: VisitDraft) throws -> CaptureState {
        guard let v = draft.captureState else { return CaptureState() }
        return try CaptureState(json: v)
    }

    public init(json: JSONValue) throws {
        let s: CaptureState
        do {
            s = try JSONDecoder().decode(CaptureState.self, from: JSONEncoder().encode(json))
        } catch {
            throw StateError.unreadable
        }
        guard s.version == Self.currentVersion else { throw StateError.unknownVersion(s.version) }
        self = s
    }

    public func json() throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(self))
    }

    /// The change that saves this state. Send it BEFORE the plan changes it goes with.
    public func change() throws -> VisitChange { .setCaptureState(try json()) }

    /// Default origin until the engineer picks one: the start of the longest wall in the reference frame, +x along it.
    public static func defaultOrigin(rooms: [ScannedRoom], referenceFrame: String) -> OriginChoice? {
        let walls = rooms.filter { $0.frame == referenceFrame }.flatMap(\.walls)
        guard let w = walls.max(by: { $0.segment.length < $1.segment.length }) else { return nil }
        return .points(origin: w.start, xToward: w.end)
    }
}

/// Turns capture events (a room scanned, an origin moved, a session aligned, a tape check typed) into the changes to
/// send: `.setCaptureState` first, then the plan upserts/removals and refreshed tape checks. Pure: works on a copy of
/// the draft, so it is tested on Linux and the app only sends the result through its VisitWriter.
public enum CapturePlanner {
    public struct Plan: Sendable {
        /// Send in this order.
        public var changes: [VisitChange]
        public var state: CaptureState
        public var warnings: [MergeWarning]
        /// Tape checks over the limit after the re-merge.
        public var scaleWarnings: [String]
        /// A2: rooms on the plan that overlap a lot and wait for the engineer's answer (same open space, redo, or
        /// separate rooms). The screen asks; `RoomOverlap.questions` gives the same list at any time.
        public var overlaps: [RoomOverlap.Question] = []
    }

    /// A room scan finished. `frame` is the AR session's frame. The room goes on the plan if its frame is the
    /// building's reference frame or is aligned; otherwise it waits in `pendingRooms`.
    public static func roomScanned(_ room: ScannedRoom, buildingID: String, in draft: VisitDraft, engineerID: String,
                                   recordedAt: String, sink: CaptureEventSink? = nil) throws -> (plan: Plan, onPlan: Bool) {
        var state = try CaptureState.load(from: draft)
        state.roomBuildings[room.roomID] = buildingID
        if state.buildings[buildingID] == nil {
            state.buildings[buildingID] = CaptureState.Building(referenceFrame: room.frame)
        }
        let onPlan = state.buildings[buildingID]?.referenceFrame == room.frame || state.frameTransforms[room.frame] != nil
        if onPlan {
            // D-R3-3: a rescan of a room already on the plan moves walls under framing placed on that floor.
            if state.rooms[room.roomID] != nil {
                state.flagFraming(buildingID: buildingID, floors: [room.floor], in: draft)
            }
            state.rooms[room.roomID] = room
            state.pendingRooms[room.roomID] = nil
            return (try remerge(buildingID: buildingID, floors: [room.floor], state: state, draft: draft,
                                engineerID: engineerID, recordedAt: recordedAt, sink: sink), true)
        }
        state.pendingRooms[room.roomID] = room
        return (Plan(changes: [try state.change()], state: state, warnings: [], scaleWarnings: []), false)
    }

    /// Move the building's origin (every floor follows). A `.wallEnd` choice is stored as the two points it means in
    /// the reference frame, so the origin stays put when that room is scanned again (new surface identifiers).
    public static func setOrigin(_ origin: OriginChoice, buildingID: String, in draft: VisitDraft, engineerID: String,
                                 recordedAt: String, sink: CaptureEventSink? = nil) throws -> Plan {
        var state = try CaptureState.load(from: draft)
        guard let b = state.buildings[buildingID] else { throw MergeError.noRooms }
        let t = try FloorPlanMerger.originTransform(origin, rooms: Array(state.rooms.values),
                                                    referenceFrame: b.referenceFrame,
                                                    frameTransforms: state.frameTransforms)
        let buildingRooms = state.rooms.values.filter { state.roomBuildings[$0.roomID] == buildingID }
        let oldChoice = b.origin ?? CaptureState.defaultOrigin(rooms: buildingRooms, referenceFrame: b.referenceFrame)
        let old = try oldChoice.map {
            try FloorPlanMerger.originTransform($0, rooms: Array(state.rooms.values), referenceFrame: b.referenceFrame,
                                                frameTransforms: state.frameTransforms)
        }
        state.buildings[buildingID]?.origin = .points(origin: t.inverse.apply(.zero), xToward: t.inverse.apply(Vec2(1, 0)))
        // A4: a moved origin is provisional until the engineer says whether it is the corner from building setup.
        state.buildings[buildingID]?.originProvisional = true
        // Round 3 review: the walls are re-numbered in the new frame; framing placed on this building's scanned plan
        // is re-numbered the same way, so it stays on the building where the engineer put it. Sketch runs are not in
        // the plan's frame and stay as they are. A run flagged "check it" stays flagged (D-R3-3): its stored points
        // are re-numbered too.
        var movedRuns: [VisitChange] = []
        if let old {
            let move = old.inverse.then(t)
            func renumber(_ pts: [PlanPoint]) -> [PlanPoint] {
                pts.map { p in
                    let m = move.apply(Vec2(p.xFt * WorldTransform.metresPerFoot, p.yFt * WorldTransform.metresPerFoot))
                    return PlanPoint(xFt: PlanMath.storeFeet(metres: m.x), yFt: PlanMath.storeFeet(metres: m.y))
                }
            }
            for r in draft.runs where r.values.buildingID == buildingID && r.values.frame == .floorplan {
                guard let pts = r.values.points, !pts.isEmpty else { continue }
                var moved = r
                moved.values.points = renumber(pts)
                if state.framingRecheck[r.id] != nil { state.framingRecheck[r.id] = moved.values.points }
                if moved.values.points != pts { movedRuns.append(.upsertFramingRun(moved)) }
            }
        }
        var plan = try remerge(buildingID: buildingID, floors: nil, state: state, draft: draft, engineerID: engineerID,
                               recordedAt: recordedAt, sink: sink)
        plan.changes += movedRuns
        return plan
    }

    /// Save an alignment of `frame` (from FloorAlignment) and put its waiting rooms on the plan.
    public static func aligned(frame: String, transform: Transform2D, buildingID: String, in draft: VisitDraft,
                               engineerID: String, recordedAt: String, sink: CaptureEventSink? = nil) throws -> Plan {
        var state = try CaptureState.load(from: draft)
        // D-R3-3: a re-alignment moves every room of that frame; a waiting rescan replaces a room on the plan.
        var floors = Set<FloorID>()
        if state.frameTransforms[frame] != nil {
            floors.formUnion(state.rooms.values.filter { $0.frame == frame }.map(\.floor))
        }
        floors.formUnion(state.pendingRooms.values.filter { $0.frame == frame && state.rooms[$0.roomID] != nil }.map(\.floor))
        if !floors.isEmpty { state.flagFraming(buildingID: buildingID, floors: floors, in: draft) }
        state.frameTransforms[frame] = transform
        for r in state.pendingRooms.values where r.frame == frame {
            state.rooms[r.roomID] = r
            state.pendingRooms[r.roomID] = nil
        }
        return try remerge(buildingID: buildingID, floors: nil, state: state, draft: draft, engineerID: engineerID,
                           recordedAt: recordedAt, sink: sink)
    }

    /// A typed tape check (from `ScaleCheck.record`): remember its wall points, then save the record.
    public static func tapeCheck(_ record: Record<MeasurementValues>, from: WallPoint, to: WallPoint,
                                 in draft: VisitDraft) throws -> [VisitChange] {
        var state = try CaptureState.load(from: draft)
        state.tapeChecks[record.id] = TapeCheckPoints(from: from, to: to)
        return [try state.change(), .upsertMeasurement(record)]
    }

    /// Re-merge the building's floors (all floors with rooms, or just `floors`) from `state`.
    public static func remerge(buildingID: String, floors: [FloorID]?, state input: CaptureState, draft: VisitDraft,
                               engineerID: String, recordedAt: String, sink: CaptureEventSink? = nil) throws -> Plan {
        var state = input
        var work = draft
        var planChanges: [VisitChange] = []
        var warnings: [MergeWarning] = []
        let buildingRooms = state.rooms.values.filter { state.roomBuildings[$0.roomID] == buildingID }
        if var b = state.buildings[buildingID], b.origin == nil {
            b.origin = CaptureState.defaultOrigin(rooms: buildingRooms, referenceFrame: b.referenceFrame)
            // A4: picked by the app, not the engineer.
            b.originProvisional = b.origin != nil
            state.buildings[buildingID] = b
            if b.origin != nil {
                CaptureEvents.record(.captureOriginProvisional, ["building_id": buildingID], to: sink)
            }
        }
        if let b = state.buildings[buildingID], let origin = b.origin {
            let floorList = floors ?? FloorID.allCases.filter { f in buildingRooms.contains { $0.floor == f } }
            for floor in floorList {
                let rooms = buildingRooms.filter { $0.floor == floor }
                guard !rooms.isEmpty else { continue }
                let result = try FloorPlanMerger().merge(MergeInput(
                    buildingID: buildingID, floor: floor, rooms: rooms, referenceFrame: b.referenceFrame,
                    frameTransforms: state.frameTransforms, origin: origin, existing: work.floorplan,
                    sources: state.sources, engineerID: engineerID, recordedAt: recordedAt,
                    partOf: state.openSpaceParts, gapDecisions: state.gapDecisions,
                    stubDecisions: state.stubDecisions, engineerSides: state.engineerSides), sink: sink)
                // Apply to the working copy so the next floor sees this floor's IDs.
                for c in result.changes { try c.apply(to: &work) }
                planChanges += result.changes
                state.sources = result.sources
                warnings += result.warnings
            }
        }
        // Tape checks follow the plan.
        let points = state.tapeChecks.mapValues { ($0.from, $0.to) }
        let refreshed = ScaleCheck.refresh(work.measurements.measurements, points: points, walls: work.floorplan.walls,
                                           sink: sink)
        let scaleWarnings = refreshed.filter { r in
            guard let taped = r.values.lengthFt, let d = r.values.differenceIn else { return false }
            return abs(d) > ScaleCheck.limitIn(forFeet: taped)
        }.map(\.id)
        planChanges += refreshed.map(VisitChange.upsertMeasurement)
        let overlaps = RoomOverlap.questions(in: state, buildingID: buildingID)
        for q in overlaps {
            CaptureEvents.record(.captureRoomOverlapFound, [
                "room_id": q.roomID, "other_room_id": q.otherRoomID, "overlap_pct": "\(q.percent)",
            ], to: sink)
        }
        return Plan(changes: [try state.change()] + planChanges, state: state, warnings: warnings,
                    scaleWarnings: scaleWarnings, overlaps: overlaps)
    }

    /// A3: the engineer's answer for one gap in a room outline. Re-merges so the room's note says it.
    public static func decideGap(_ decision: GapDecision, gapKey: String, buildingID: String, in draft: VisitDraft,
                                 engineerID: String, recordedAt: String, sink: CaptureEventSink? = nil) throws -> Plan {
        // A taped length must be positive and a reason at least 3 letters (as for every other reason).
        if decision != .rescan && !decision.resolves { throw MergeError.badGapAnswer }
        var state = try CaptureState.load(from: draft)
        state.gapDecisions[gapKey] = decision
        let kind: String
        switch decision {
        case .rescan: kind = "rescan"
        case .taped: kind = "taped"
        case .openSide: kind = "open_side"
        case .reason: kind = "reason"
        }
        CaptureEvents.record(.captureOutlineGapResolved, [
            "room_id": String(gapKey.prefix { $0 != ":" }), "decision": kind,
        ], to: sink)
        return try remerge(buildingID: buildingID, floors: nil, state: state, draft: draft, engineerID: engineerID,
                           recordedAt: recordedAt, sink: sink)
    }

    /// A3: keep or remove a short, low piece that may be furniture. "Remove" drops that scanned surface from the
    /// merge (its wall goes from the plan); the scan file itself is not changed.
    public static func decideFurniture(_ decision: StubDecision, surfaceIdentifier: String, buildingID: String,
                                       in draft: VisitDraft, engineerID: String, recordedAt: String,
                                       sink: CaptureEventSink? = nil) throws -> Plan {
        var state = try CaptureState.load(from: draft)
        guard let room = state.rooms.values.first(where: { r in r.walls.contains { $0.identifier == surfaceIdentifier } })
        else { throw MergeError.wallNotFound(surfaceIdentifier) }
        state.stubDecisions[surfaceIdentifier] = decision
        CaptureEvents.record(.capturePossibleFurnitureResolved, [
            "room_id": state.openSpaceParts[room.roomID] ?? room.roomID, "decision": decision.rawValue,
        ], to: sink)
        return try remerge(buildingID: buildingID, floors: nil, state: state, draft: draft, engineerID: engineerID,
                           recordedAt: recordedAt, sink: sink)
    }
}
