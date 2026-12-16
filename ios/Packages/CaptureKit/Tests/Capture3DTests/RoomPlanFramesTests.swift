import CaptureCore
import CaptureModels
import FloorPlan
import Foundation
import XCTest
@testable import Capture3D

/// V-03 (review C): RoomPlan sessions as `roomplan_session` scan frames, the reference session tied to the building,
/// room-scan photos with their pose in that frame. Made-up building and rooms (feet turned into metres).
final class RoomPlanFramesTests: XCTestCase {
    let ft = WorldTransform.metresPerFoot
    let at = "2026-12-18T17:12:00Z"

    func p(_ x: Double, _ y: Double) -> Vec2 { Vec2(x * ft, y * ft) }

    func room(_ id: String, frame: String, prefix: String, corners: [Vec2]) -> ScannedRoom {
        var walls: [ScannedWall] = []
        for i in corners.indices {
            walls.append(ScannedWall(identifier: "\(prefix)-w\(i + 1)", start: corners[i],
                                     end: corners[(i + 1) % corners.count], heightM: 8 * ft))
        }
        return ScannedRoom(roomID: id, name: "Kitchen", floor: .first, frame: frame, walls: walls, openings: [],
                           scanFile: PackageFormat.roomScan(id))
    }

    func draft() throws -> VisitDraft {
        var d = VisitDraft(visitID: "V20261218-K7Q2M9XA",
                           project: ProjectRef(projectNumber: "0000000001", address: "100 Example Street (fictional)",
                                               jobType: .remodel),
                           engineer: EngineerRef(engineerID: "ENG-0007", name: "Sample Engineer (fictional)"),
                           startedAt: "2026-12-18T17:02:00Z",
                           device: Manifest.Device(model: "iPad", osVersion: "18.0", appVersion: "0.2.0", appBuild: "1"),
                           standinsActive: [], checklist: [], standardListVersion: "0.1-draft",
                           fable: .init(status: .standin, schemaVersion: nil), questions: nil)
        let b = Record(id: "B-1", values: BuildingValues(name: "Main house", origin: "Front-left outside corner",
                                                         xAxis: "Along the front wall", yAxis: "Along the left wall",
                                                         northAngleDeg: nil, floorIDs: [.first], tapeCheckIDs: []),
                       evidence: Evidence(method: .measured, recordedBy: "ENG-0007", recordedAt: at,
                                          nullReasons: ["north_angle_deg": "No compass on this device"]))
        try VisitChange.upsertBuilding(b).apply(to: &d)
        return d
    }

    func send(_ changes: [VisitChange], to d: inout VisitDraft) throws {
        for c in changes { try JSONDecoder().decode(VisitChange.self, from: JSONEncoder().encode(c)).apply(to: &d) }
    }

    /// A camera 2 ft along the room's x, 1.5 m up, 3 ft into the room (ARKit: -z = plan +y), looking along plan +x.
    let cameraInSession: [Double] = [0, 0, 1, 0, 0, 1, 0, 0, -1, 0, 0, 0, 2 * 0.3048, 1.5, -3 * 0.3048, 1]

    func testReferenceSessionIsAFrameWithItsRoomsTiedAndRoomScanPhotosGetPositions() throws {
        var d = try draft()
        // Scan start (v2 on): the session gets a frame. Asking again for the same session gives the same frame.
        let (sf, open) = try RoomPlanFrames.frame(forSession: "session:A", label: "Room scans (RoomPlan)", startedAt: at, in: d)
        try send(open, to: &d)
        XCTAssertEqual(sf, "SF-1")
        XCTAssertEqual(try RoomPlanFrames.frame(forSession: "session:A", label: "x", startedAt: at, in: d).changes, [])
        XCTAssertEqual(d.scanFrames?.frames.first?.kind, .roomplanSession)

        // A photo during the scan: pose in the session's frame; not placed yet (no origin), so position null.
        let pose = try XCTUnwrap(RoomPlanFrames.pose(session: "session:A", transformM: cameraInSession, in: d))
        XCTAssertEqual(pose.frameID, sf)
        XCTAssertNil(RoomPlanFrames.pose(session: "session:Z", transformM: cameraInSession, in: d))
        let photo = PhotoMeta(id: "IMG_001", takenAt: at, takenBy: "ENG-0007", roomID: "R-1", checklistItemIDs: [],
                              elementIDs: [], wallID: nil, gps: nil, pose: CameraPose(frame: "scan:R-1", transform: cameraInSession),
                              widthPx: 4, heightPx: 3, nullReasons: ["gps": "Not read during a room scan"])
        try VisitChange.addPhoto(photo).apply(to: &d)
        let reg = ScanFrameRegistry(file: d.scanFrames, projectNumber: "0000000001", visitID: d.visitID)
        try VisitChange.setV2Position(recordID: "IMG_001", V2Records.position(pose: pose, registry: reg,
                                                                              noPoseReason: V2Records.noARSessionReason)).apply(to: &d)
        XCTAssertNil(d.v2Positions["IMG_001"]?.position)

        // The room is saved: the plan merge picks an origin (start of the longest wall, here (0, 0) along +x).
        let kitchen = room("R-1", frame: "session:A", prefix: "k", corners: [p(0, 0), p(15, 0), p(15, 12), p(0, 12)])
        try send(try CapturePlanner.roomScanned(kitchen, buildingID: "B-1", in: d, engineerID: "ENG-0007",
                                                recordedAt: at).plan.changes, to: &d)
        let changes = try RoomPlanFrames.sync(in: d)
        try send(changes, to: &d)
        let frame = try XCTUnwrap(d.scanFrames?.frames.first { $0.id == sf })
        XCTAssertEqual(frame.roomIDs, ["R-1"])
        XCTAssertEqual(frame.toBuilding?.method, .referenceFrame)
        XCTAssertEqual(frame.toBuilding?.verticalTied, false, "RoomPlan's floor height is not known here")
        XCTAssertEqual(frame.nullReasons, [:])
        // The photo's position follows: 2 ft, 3 ft in plan feet, looking along +x; no height (not tied vertically).
        let pos = try XCTUnwrap(d.v2Positions["IMG_001"]?.position)
        XCTAssertEqual(pos.xFt, 2, accuracy: 0.01)
        XCTAssertEqual(pos.yFt, 3, accuracy: 0.01)
        XCTAssertNil(pos.zFt)
        XCTAssertEqual(pos.headingDeg ?? -1, 0, accuracy: 0.1)
        XCTAssertEqual(d.v2Positions["IMG_001"]?.nullReasons["position.z_ft"], FrameMath.noHeightTieReason)
        // Nothing left to do: a second sync sends nothing.
        XCTAssertEqual(try RoomPlanFrames.sync(in: d), [])
        // The Swift checker (the validator's rules) accepts the frames and the position.
        let problems = PackageChecker.check(draft: d, fileExists: { _ in true })
            .filter { $0.contains("scan frame") || $0.contains("IMG_001") || $0.contains("position") }
        XCTAssertEqual(problems, [])

        // Moving the origin moves the tie and the photo's position with it (never a stale position).
        try send(try CapturePlanner.setOrigin(.points(origin: p(15, 0), xToward: p(15, 12)), buildingID: "B-1", in: d,
                                              engineerID: "ENG-0007", recordedAt: at).changes, to: &d)
        try send(try RoomPlanFrames.sync(in: d), to: &d)
        let moved = try XCTUnwrap(d.v2Positions["IMG_001"]?.position)
        XCTAssertNotEqual(moved.xFt, pos.xFt, accuracy: 0.5)
        XCTAssertEqual(PackageChecker.check(draft: d, fileExists: { _ in true })
            .filter { $0.contains("scan frame") || $0.contains("IMG_001") || $0.contains("position") }, [])
    }

    func testOtherSessionStaysUntiedAndARedoMovesTheRoom() throws {
        var d = try draft()
        let (a, openA) = try RoomPlanFrames.frame(forSession: "session:A", label: "Room scans", startedAt: at, in: d)
        try send(openA, to: &d)
        try send(try CapturePlanner.roomScanned(room("R-1", frame: "session:A", prefix: "k",
                                                     corners: [p(0, 0), p(15, 0), p(15, 12), p(0, 12)]),
                                                buildingID: "B-1", in: d, engineerID: "ENG-0007", recordedAt: at).plan.changes,
                 to: &d)
        // A second RoomPlan session: its own frame. Its room is not aligned yet (not on the plan), so not listed.
        let (b, openB) = try RoomPlanFrames.frame(forSession: "session:B", label: "Room scans", startedAt: at, in: d)
        try send(openB, to: &d)
        XCTAssertNotEqual(a, b)
        try send(try CapturePlanner.roomScanned(room("R-2", frame: "session:B", prefix: "b",
                                                     corners: [p(0, 0), p(10, 0), p(10, 10), p(0, 10)]),
                                                buildingID: "B-1", in: d, engineerID: "ENG-0007", recordedAt: at).plan.changes,
                 to: &d)
        try send(try RoomPlanFrames.sync(in: d), to: &d)
        let fb = try XCTUnwrap(d.scanFrames?.frames.first { $0.id == b })
        XCTAssertNil(fb.toBuilding)
        XCTAssertEqual(fb.nullReasons["to_building"], RoomPlanFrames.notReferenceReason)
        XCTAssertEqual(d.scanFrames?.frames.first { $0.id == a }?.roomIDs, ["R-1"])
        XCTAssertFalse(fb.roomIDs.contains("R-2"), "R-2 is waiting for alignment, not on the plan")
        // Aligned: R-2 is on the plan, scanned in session B → listed in B's frame (still untied in 3D).
        try send(try CapturePlanner.aligned(frame: "session:B", transform: Transform2D(rotation: 0, translation: p(15, 0)),
                                            buildingID: "B-1", in: d, engineerID: "ENG-0007", recordedAt: at).changes, to: &d)
        try send(try RoomPlanFrames.sync(in: d), to: &d)
        XCTAssertEqual(d.scanFrames?.frames.first { $0.id == b }?.roomIDs, ["R-2"])
        XCTAssertNil(d.scanFrames?.frames.first { $0.id == b }?.toBuilding)
        XCTAssertEqual(PackageChecker.check(draft: d, fileExists: { _ in true }).filter { $0.contains("scan frame") }, [])
    }

    func testV1VisitGetsNothing() throws {
        let d = try draft()
        XCTAssertEqual(try RoomPlanFrames.sync(in: d), [])
        XCTAssertNil(RoomPlanFrames.pose(session: "session:A", transformM: cameraInSession, in: d))
    }
}
