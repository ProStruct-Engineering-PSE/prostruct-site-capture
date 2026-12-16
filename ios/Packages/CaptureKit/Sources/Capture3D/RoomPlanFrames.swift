import CaptureModels
import FloorPlan
import Foundation

// V-03 (review C): RoomPlan room scans in the shared scan frame. Each RoomPlan session ("session:<uuid>", the frame
// its rooms' positions are in, `ScannedRoom.frame`) is one `roomplan_session` scan frame with the rooms scanned in it.
// The building's reference session (where the origin was chosen, `CaptureState.Building.referenceFrame`) is tied to
// the building with `SharedFrame.referenceTie` (the v1 origin transform). Photos and voice notes taken during a room
// scan get their pose in that frame (`scan_pose`) and, once it is tied, a position in the building.
//
// Kept simple on purpose:
// - Other sessions (a second floor, a separate session aligned on the plan with two points) stay untied with a reason:
//   their 2D alignment has no residual or point count to write, and no height.
// - The RoomPlan floor height is not known here, so the reference tie is not vertical (`vertical_tied` false): z_ft is
//   null with a reason. NEEDS DEVICE TEST (V-T08).
// - Pure: the app sends the returned changes through its VisitWriter (only with the "3D scans and video" setting on,
//   so a v1 visit never gets scan frames).

public enum RoomPlanFrames {
    /// Reason on a RoomPlan session frame that is not the building's reference session.
    public static let notReferenceReason = "Room scan session aligned on the plan only (2D), not tied in 3D"
    /// Reason on the reference session before an origin is chosen.
    public static let noOriginReason = "The building origin is not chosen yet"

    /// The scan frame of a RoomPlan session, opened at scan start if it has none yet. Returns the frame ID and the
    /// changes to send (empty when it already existed): scan frames first, then the capture state that maps the
    /// session to the frame (a crash between them leaves an unused untied frame, which is valid).
    public static func frame(forSession session: String, label: String, startedAt: String,
                             in draft: VisitDraft) throws -> (frameID: String, changes: [VisitChange]) {
        var state = try CaptureState.load(from: draft)
        var registry = ScanFrameRegistry(file: draft.scanFrames, projectNumber: draft.project.projectNumber ?? "",
                                         visitID: draft.visitID)
        if let id = state.roomPlanFrames[session], registry.file.frames.contains(where: { $0.id == id }) {
            return (id, [])
        }
        let id = registry.open(kind: .roomplanSession, label: label, startedAt: startedAt)
        state.roomPlanFrames[session] = id
        return (id, [.setScanFrames(registry.file), try state.change()])
    }

    /// `scan_pose` for a photo or note taken during a room scan: the camera transform of the RoomPlan session
    /// (4x4 column-major, metres) in that session's scan frame. nil when the session has no frame (v2 off).
    public static func pose(session: String, transformM: [Double], in draft: VisitDraft) -> ScanPose? {
        guard let state = try? CaptureState.load(from: draft), let id = state.roomPlanFrames[session],
              draft.scanFrames?.frames.contains(where: { $0.id == id }) == true,
              transformM.count == 16, FrameMath.isRigid(transformM) else { return nil }
        return ScanPose(frameID: id, transformM: transformM)
    }

    /// Bring the RoomPlan session frames in line with the plan, after a room scan, an origin change or an alignment:
    /// each frame lists the rooms on the plan that were scanned in its session; the reference session of each building
    /// is tied (reference_frame) once an origin is chosen; then every photo/note position is recomputed from its
    /// scan_pose and the current ties (so a moved origin never leaves a stale position). Returns the changes to send;
    /// empty when nothing changed or the visit has no RoomPlan session frames.
    public static func sync(in draft: VisitDraft) throws -> [VisitChange] {
        let state = try CaptureState.load(from: draft)
        guard !state.roomPlanFrames.isEmpty else { return [] }
        var registry = ScanFrameRegistry(file: draft.scanFrames, projectNumber: draft.project.projectNumber ?? "",
                                         visitID: draft.visitID)
        let onPlan = Set(draft.floorplan.rooms.map(\.id))
        let known = Set(registry.file.frames.map(\.id))
        let sessions = state.roomPlanFrames.filter { known.contains($0.value) }

        // Rooms: from the capture state (a room is in exactly one session there), only rooms on the plan. Cleared
        // first, so a room that moved to another session (a redo) never sits in two frames on the way.
        for frameID in Set(sessions.values) { try registry.setRooms([], of: frameID) }
        for (session, frameID) in sessions.sorted(by: { $0.value < $1.value }) {
            let rooms = state.rooms.values.filter { $0.frame == session && onPlan.contains($0.roomID) }.map(\.roomID)
            try registry.setRooms(rooms.sorted { idOrder($0, $1) }, of: frameID)
        }

        // Ties: the reference session of each building with an origin; every other session frame untied.
        var tied: [String: FrameTie] = [:]
        for (buildingID, b) in state.buildings.sorted(by: { $0.key < $1.key }) {
            guard let frameID = sessions[b.referenceFrame], tied[frameID] == nil else { continue }
            guard let origin = b.origin else { continue }
            let rooms = state.rooms.values.filter { state.roomBuildings[$0.roomID] == buildingID }
            guard let t = try? FloorPlanMerger.originTransform(origin, rooms: Array(rooms),
                                                                referenceFrame: b.referenceFrame,
                                                                frameTransforms: state.frameTransforms) else { continue }
            tied[frameID] = SharedFrame.referenceTie(buildingID: buildingID, origin: t, floorYM: nil)
        }
        for frameID in Set(sessions.values).sorted() {
            if let tie = tied[frameID] {
                if registry.tie(of: frameID) != tie { try registry.tie(frameID, tie) }
            } else {
                let isReference = state.buildings.values.contains { sessions[$0.referenceFrame] == frameID }
                let reason = isReference ? noOriginReason : notReferenceReason
                let current = registry.file.frames.first { $0.id == frameID }
                if current?.toBuilding != nil || current?.nullReasons["to_building"] != reason {
                    try registry.markUntied(frameID, reason: reason)
                }
            }
        }

        var changes: [VisitChange] = []
        if registry.file != draft.scanFrames { changes.append(.setScanFrames(registry.file)) }
        // Positions follow the current ties.
        for (id, entry) in draft.v2Positions.sorted(by: { $0.key < $1.key }) {
            guard let pose = entry.scanPose else { continue }
            let fresh = V2Records.position(pose: pose, registry: registry, noPoseReason: V2Records.noARSessionReason)
            if fresh != entry { changes.append(.setV2Position(recordID: id, fresh)) }
        }
        return changes
    }

    /// "R-2" before "R-10".
    static func idOrder(_ a: String, _ b: String) -> Bool {
        let na = Identifiers.number(in: a) ?? 0, nb = Identifiers.number(in: b) ?? 0
        return na != nb ? na < nb : a < b
    }
}
