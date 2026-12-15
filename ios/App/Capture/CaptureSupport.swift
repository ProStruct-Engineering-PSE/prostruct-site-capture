#if os(iOS)
import CaptureModels
import FloorPlan
import Foundation
import simd

// Shared helpers for the capture screens (Agent B). iOS only; the logic they call lives in CaptureKit's FloorPlan
// module and is tested on Linux.

enum CaptureClock {
    static func now() -> String { Timestamps.string(Date()) }
}

extension simd_float4x4 {
    /// 16 numbers, column-major (columns.0.x, columns.0.y, ... columns.3.w), as CameraPose and ScannedWall expect.
    var columnMajor: [Double] {
        [columns.0, columns.1, columns.2, columns.3].flatMap { [Double($0.x), Double($0.y), Double($0.z), Double($0.w)] }
    }
}

/// Scan bookkeeping the package does not hold, kept per visit next to (not inside) the visit folder so it never
/// ends up in the package: each room's plain scan values and frame, the building's origin and reference frame, the
/// alignments of other sessions/floors, and which RoomPlan surfaces made which wall.
/// Contract request: move this into VisitDraft (journaled) so a crash between a merge and this save can't lose it.
struct ScanState: Codable, Equatable {
    struct Building: Codable, Equatable {
        var referenceFrame: String
        var origin: OriginChoice?
    }
    var buildings: [String: Building] = [:]
    /// Frame -> transform into its building's reference frame.
    var frameTransforms: [String: Transform2D] = [:]
    /// Room ID -> what the merge needs (positions in the room's own frame).
    var rooms: [String: ScannedRoom] = [:]
    /// Room ID -> a scan in a frame not aligned yet. Moves to `rooms` once its frame is aligned; until then the
    /// room's previous scan (if any) stays on the plan.
    var pendingRooms: [String: ScannedRoom] = [:]
    /// Room ID -> building ID.
    var roomBuildings: [String: String] = [:]
    var sources = ScanSourceMap()
}

/// Loads and saves ScanState atomically in Application Support/ScanState/<visit id>.json.
struct ScanStateStore {
    let visitID: String

    private var url: URL {
        let base = (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                 appropriateFor: nil, create: true))
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("ScanState", isDirectory: true).appendingPathComponent("\(visitID).json")
    }

    func load() -> ScanState {
        guard let data = try? Data(contentsOf: url), let s = try? JSONDecoder().decode(ScanState.self, from: data) else {
            return ScanState()
        }
        return s
    }

    func save(_ state: ScanState) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(state).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}

/// Re-merges a building's floors from the saved scan state and sends the changes. Used after a scan, a redo, an
/// origin change or an alignment.
@MainActor
enum PlanUpdater {
    struct Outcome {
        var warnings: [MergeWarning] = []
        var changeCount = 0
    }

    /// Default origin until the engineer picks one: the start of the longest wall in the reference frame, +x along
    /// it. Saved, so the plan doesn't jump when more rooms are scanned.
    static func defaultOrigin(rooms: [ScannedRoom], referenceFrame: String) -> OriginChoice? {
        let walls = rooms.filter { $0.frame == referenceFrame }.flatMap(\.walls)
        guard let w = walls.max(by: { $0.segment.length < $1.segment.length }) else { return nil }
        return .points(origin: w.start, xToward: w.end)
    }

    static func remerge(buildingID: String, floors: [FloorID]? = nil, state: inout ScanState, writer: VisitWriter,
                        engineerID: String) throws -> Outcome {
        var outcome = Outcome()
        guard var building = state.buildings[buildingID] else { return outcome }
        let buildingRooms = state.rooms.values.filter { state.roomBuildings[$0.roomID] == buildingID }
        if building.origin == nil {
            building.origin = defaultOrigin(rooms: buildingRooms, referenceFrame: building.referenceFrame)
            state.buildings[buildingID] = building
        }
        guard let origin = building.origin else { return outcome }
        let floorList = floors ?? FloorID.allCases.filter { f in buildingRooms.contains { $0.floor == f } }
        for floor in floorList {
            let rooms = buildingRooms.filter { $0.floor == floor }
            guard !rooms.isEmpty else { continue }
            let result = try FloorPlanMerger().merge(MergeInput(
                buildingID: buildingID, floor: floor, rooms: rooms, referenceFrame: building.referenceFrame,
                frameTransforms: state.frameTransforms, origin: origin, existing: writer.draft.floorplan,
                sources: state.sources, engineerID: engineerID, recordedAt: CaptureClock.now()))
            for change in result.changes { try writer.apply(change) }
            state.sources = result.sources
            outcome.warnings += result.warnings
            outcome.changeCount += result.changes.count
        }
        return outcome
    }
}
#endif
