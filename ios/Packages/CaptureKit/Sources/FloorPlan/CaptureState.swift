import CaptureModels
import Foundation

// B-09: the capture bookkeeping the package does not hold, journaled in the visit (`VisitDraft.captureState`, sent
// with `VisitChange.setCaptureState`) so a crash can't separate it from the plan it produced. Never written into the
// package. Holds: each room's plain scan values and frame, rooms waiting for alignment, each building's reference
// frame and origin, frame alignments, which RoomPlan surfaces made which element, and the two wall end points of each
// tape check (so tape checks are recomputed after every re-merge).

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
        public init(referenceFrame: String, origin: OriginChoice? = nil) {
            self.referenceFrame = referenceFrame; self.origin = origin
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

    public init() {
        version = Self.currentVersion; buildings = [:]; frameTransforms = [:]; rooms = [:]; pendingRooms = [:]
        roomBuildings = [:]; sources = ScanSourceMap(); tapeChecks = [:]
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
        state.buildings[buildingID]?.origin = .points(origin: t.inverse.apply(.zero), xToward: t.inverse.apply(Vec2(1, 0)))
        return try remerge(buildingID: buildingID, floors: nil, state: state, draft: draft, engineerID: engineerID,
                           recordedAt: recordedAt, sink: sink)
    }

    /// Save an alignment of `frame` (from FloorAlignment) and put its waiting rooms on the plan.
    public static func aligned(frame: String, transform: Transform2D, buildingID: String, in draft: VisitDraft,
                               engineerID: String, recordedAt: String, sink: CaptureEventSink? = nil) throws -> Plan {
        var state = try CaptureState.load(from: draft)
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
            state.buildings[buildingID] = b
        }
        if let b = state.buildings[buildingID], let origin = b.origin {
            let floorList = floors ?? FloorID.allCases.filter { f in buildingRooms.contains { $0.floor == f } }
            for floor in floorList {
                let rooms = buildingRooms.filter { $0.floor == floor }
                guard !rooms.isEmpty else { continue }
                let result = try FloorPlanMerger().merge(MergeInput(
                    buildingID: buildingID, floor: floor, rooms: rooms, referenceFrame: b.referenceFrame,
                    frameTransforms: state.frameTransforms, origin: origin, existing: work.floorplan,
                    sources: state.sources, engineerID: engineerID, recordedAt: recordedAt))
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
        return Plan(changes: [try state.change()] + planChanges, state: state, warnings: warnings,
                    scaleWarnings: scaleWarnings)
    }
}
