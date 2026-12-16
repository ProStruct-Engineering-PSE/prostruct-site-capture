#if os(iOS)
import Capture3D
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

/// Sends a capture plan (FloorPlan.CapturePlanner) through the visit writer: `.setCaptureState` first, then the plan
/// upserts and removals, each journaled before it is applied. The scan bookkeeping lives in the journaled
/// `VisitDraft.captureState` (B-09), so a crash can't separate it from the plan it produced.
@MainActor
enum PlanSender {
    static func send(_ plan: CapturePlanner.Plan, writer: VisitWriter) throws {
        for change in plan.changes { try writer.apply(change) }
        try syncRoomPlanFrames(writer: writer)
    }

    /// v2 (V-03): after a room scan, an origin change or an alignment, the RoomPlan session frames follow the plan
    /// (rooms, reference tie) and photo/note positions follow the ties. Sends nothing in a visit without RoomPlan
    /// session frames (v1, or the setting off).
    static func syncRoomPlanFrames(writer: VisitWriter) throws {
        for change in try RoomPlanFrames.sync(in: writer.draft) { try writer.apply(change) }
    }

    static func send(_ changes: [VisitChange], writer: VisitWriter) throws {
        for change in changes { try writer.apply(change) }
    }

    /// The capture state saved in the visit (empty if none yet, or unreadable).
    static func state(_ writer: VisitWriter) -> CaptureState {
        (try? CaptureState.load(from: writer.draft)) ?? CaptureState()
    }
}
#endif
