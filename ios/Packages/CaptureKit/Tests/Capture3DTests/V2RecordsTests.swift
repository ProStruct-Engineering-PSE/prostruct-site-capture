import CaptureModels
import FloorPlan
import Foundation
import XCTest
@testable import Capture3D

final class V2RecordsTests: XCTestCase {
    let ply = (vertexCount: 4, faceCount: 4, bounds: MeshBounds(min: [0, 0, 0], max: [1, 1, 1]))

    func mesh(frame: String?, frameReason: String?, coverage: MeshCoverage?, coverageReason: String?) throws -> MeshMeta {
        try V2Records.meshMeta(id: "MESH-1", kind: .attic, label: "Attic over the garage", engineerID: "ENG-0007",
                               startedAt: "2026-12-18T17:45:00Z", endedAt: "2026-12-18T17:49:00Z", roomID: nil,
                               checklistItemIDs: ["FR-2"], scanFrameID: frame, scanFrameNullReason: frameReason,
                               thermalMax: .fair, ply: ply, hasClassification: true, coverage: coverage,
                               coverageNullReason: coverageReason, endedBecause: .stopped)
    }

    func testMeshRecordNullRules() throws {
        let m = try mesh(frame: "SF-4", frameReason: nil, coverage: MeshCoverage(cellSizeM: 0.5, cellsCovered: 10, holes: 1),
                         coverageReason: "ignored when there is a value")
        XCTAssertEqual(m.nullReasons, [:])
        XCTAssertEqual(m.usdzFile, "meshes/MESH-1.usdz")
        XCTAssertEqual(m.plyFile, "meshes/MESH-1.ply")
        XCTAssertEqual(m.rangeLimitM, 5.0)
        XCTAssertEqual(m.vertexCount, 4)
        XCTAssertEqual(m.formatVersion, "0.1")
        XCTAssertThrowsError(try mesh(frame: nil, frameReason: " ", coverage: nil, coverageReason: "No coverage grid")) {
            XCTAssertEqual($0 as? V2RecordError, .nullWithoutReason("scan_frame_id"))
        }
        XCTAssertThrowsError(try mesh(frame: "SF-1", frameReason: nil, coverage: nil, coverageReason: nil)) {
            XCTAssertEqual($0 as? V2RecordError, .nullWithoutReason("coverage"))
        }
        let untied = try mesh(frame: nil, frameReason: "Scan was kept without a frame", coverage: nil,
                              coverageReason: "Coverage not computed")
        XCTAssertEqual(untied.nullReasons, ["scan_frame_id": "Scan was kept without a frame",
                                            "coverage": "Coverage not computed"])
        // Encodes every required key, nulls as null.
        let o = try PackageJSON.tree(untied).objectValue!
        for k in ["room_id", "scan_frame_id", "coverage", "note", "carried_from_visit"] { XCTAssertEqual(o[k], .null, k) }
    }

    func testVideoRecordStoresRealFormatAndRequested() throws {
        let rec = VideoFormatOption(widthPx: 1920, heightPx: 1440, fps: 30)
        let v = try V2Records.videoMeta(id: "VID-2", engineerID: "ENG-0007", startedAt: "2026-12-18T17:54:00Z",
                                        endedAt: "2026-12-18T17:55:00Z", roomID: nil, checklistItemIDs: [],
                                        scanFrameID: "SF-3", scanFrameNullReason: nil, thermalMax: .nominal,
                                        recorded: rec, frameCount: 1800, durationS: 60.0004, codec: "hevc",
                                        intrinsics: nil, intrinsicsNullReason: "Camera intrinsics not reported",
                                        endedBecause: .segmentLimit, continuesVideoID: "VID-1")
        XCTAssertEqual(v.widthPx, 1920); XCTAssertEqual(v.heightPx, 1440); XCTAssertEqual(v.fpsNominal, 30)
        XCTAssertEqual(v.requested, VideoFormat(widthPx: 3840, heightPx: 2160, fps: 30))
        XCTAssertFalse(v.hasAudio)
        XCTAssertEqual(v.file, "video/VID-2.mov"); XCTAssertEqual(v.poseLog, "video/VID-2.poses.jsonl")
        XCTAssertEqual(v.continuesVideoID, "VID-1")
        XCTAssertEqual(v.durationS, 60.0)
        XCTAssertEqual(v.nullReasons, ["intrinsics": "Camera intrinsics not reported"])
        XCTAssertThrowsError(try V2Records.videoMeta(id: "VID-3", engineerID: "ENG-0007", startedAt: "2026-12-18T17:54:00Z",
                                                     endedAt: "2026-12-18T17:55:00Z", roomID: nil, checklistItemIDs: [],
                                                     scanFrameID: nil, scanFrameNullReason: nil, thermalMax: .nominal,
                                                     recorded: rec, frameCount: 10, durationS: 1, codec: "hevc",
                                                     intrinsics: CameraIntrinsics(fxPx: 1, fyPx: 1, cxPx: 1, cyPx: 1),
                                                     intrinsicsNullReason: nil, endedBecause: .stopped,
                                                     continuesVideoID: nil)) {
            XCTAssertEqual($0 as? V2RecordError, .nullWithoutReason("scan_frame_id"))
        }
    }

    func testPhotoPositions() throws {
        var reg = ScanFrameRegistry(file: nil, projectNumber: "0000000001", visitID: "V20261218-M3SH8VD2")
        let tied = reg.open(kind: .arSession, label: "Exterior", startedAt: "2026-12-18T17:50:00Z")
        let loose = reg.open(kind: .arSession, label: "Crawl space", startedAt: "2026-12-18T17:31:00Z")
        try reg.tie(tied, SharedFrame.referenceTie(buildingID: "B-1", origin: .identity, floorYM: 0))

        // No AR session: both null with the reason.
        let none = V2Records.position(pose: nil, registry: reg, noPoseReason: V2Records.noARSessionReason)
        let r0 = none.nullReasons
        XCTAssertNil(none.scanPose); XCTAssertNil(none.position)
        XCTAssertEqual(r0, ["scan_pose": "Taken with the plain camera, outside an AR session",
                            "position": "Taken with the plain camera, outside an AR session"])
        // Pose in an untied frame: position null with a reason.
        let pose = ScanPose(frameID: loose, transformM: FrameMath.identity)
        let half = V2Records.position(pose: pose, registry: reg, noPoseReason: V2Records.noARSessionReason)
        let r1 = half.nullReasons
        XCTAssertEqual(half.scanPose, pose)
        XCTAssertNil(half.position)
        XCTAssertEqual(Array(r1.keys), ["position"])
        // Tied frame: the same position as FrameMath.
        let p2 = ScanPose(frameID: tied, transformM: [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 3.048, 1.524, -6.096, 1])
        let full = V2Records.position(pose: p2, registry: reg, noPoseReason: V2Records.noARSessionReason)
        let r2 = full.nullReasons
        XCTAssertEqual(full.position, PlanPosition(buildingID: "B-1", xFt: 10, yFt: 20, zFt: 5, headingDeg: 90))
        XCTAssertEqual(r2, [:])
        // A broken pose or an unknown frame is never written.
        let bad = V2Records.position(pose: ScanPose(frameID: tied, transformM: [1, 2, 3]), registry: reg,
                                     noPoseReason: V2Records.noARSessionReason)
        let r3 = bad.nullReasons
        XCTAssertNil(bad.scanPose); XCTAssertNil(bad.position)
        XCTAssertEqual(r3["scan_pose"], V2Records.unusablePoseReason)
        let unknown = V2Records.position(pose: ScanPose(frameID: "SF-9", transformM: FrameMath.identity), registry: reg,
                                              noPoseReason: V2Records.noARSessionReason)
        XCTAssertNil(unknown.scanPose)
    }

    func testMeasuredFpsGoesIntoTheNote() throws {
        XCTAssertEqual(V2Records.measuredFpsNote(29.64), "Measured frame rate 29.6 fps (frames written / duration)")
        let v = try V2Records.videoMeta(
            id: "VID-1", engineerID: "ENG-0007", startedAt: "2026-12-18T17:52:00Z", endedAt: "2026-12-18T17:53:00Z",
            roomID: nil, checklistItemIDs: [], scanFrameID: nil, scanFrameNullReason: "No frame in this test",
            thermalMax: .nominal, recorded: VideoFormatOption(widthPx: 1920, heightPx: 1440, fps: 30), frameCount: 10,
            durationS: 0.34, codec: "hevc", intrinsics: nil, intrinsicsNullReason: "Not in this test",
            endedBecause: .stopped, continuesVideoID: nil, note: V2Records.measuredFpsNote(29.6))
        XCTAssertEqual(v.fpsNominal, 30)
        XCTAssertEqual(v.note, "Measured frame rate 29.6 fps (frames written / duration)")
    }

    func testNextIDsSkipFilesOnDisk() {
        var d = blankDraft()
        XCTAssertEqual(V2Records.nextMeshID(in: d), "MESH-1")
        XCTAssertEqual(V2Records.nextVideoID(in: d), "VID-1")
        d.meshes = [try! mesh(frame: "SF-1", frameReason: nil, coverage: nil, coverageReason: "Not computed")]
        XCTAssertEqual(V2Records.nextMeshID(in: d), "MESH-2")
        XCTAssertEqual(V2Records.nextMeshID(in: d) { $0 == "meshes/MESH-2.ply" }, "MESH-3")
        XCTAssertEqual(V2Records.nextVideoID(in: d) { $0 == "video/VID-1.poses.jsonl" }, "VID-2")
    }
}
