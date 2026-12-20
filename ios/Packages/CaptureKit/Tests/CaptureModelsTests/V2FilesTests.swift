import Foundation
import XCTest
@testable import CaptureModels

let v2Package = repoRoot.appendingPathComponent("samples/packages/0000000001/V20261218-M3SH8VD2")

final class V2FilesTests: XCTestCase {
    func names(_ dir: String, _ suffix: String) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: v2Package.appendingPathComponent(dir).path)
            .filter { $0.hasSuffix(suffix) && !$0.hasSuffix(".poses.jsonl") }.sorted()
    }

    /// Every JSON file of the made-up v2 sample decodes and encodes back to the same JSON tree (only the sample's
    /// "_note" label is not carried).
    func testV2SampleRoundTrips() throws {
        try assertRoundTrip(Manifest.self, v2Package.appendingPathComponent("manifest.json"))
        try assertRoundTrip(ScanFramesFile.self, v2Package.appendingPathComponent("scan_frames.json"), ignoring: ["_note"])
        try assertRoundTrip(CaptureV2File.self, v2Package.appendingPathComponent("capture_v2.json"), ignoring: ["_note"])
        for n in try names("meshes", ".json") {
            try assertRoundTrip(MeshMeta.self, v2Package.appendingPathComponent("meshes/\(n)"), ignoring: ["_note"])
        }
        for n in try names("video", ".json") {
            try assertRoundTrip(VideoMeta.self, v2Package.appendingPathComponent("video/\(n)"), ignoring: ["_note"])
        }
        for n in try names("photos", ".json") {
            try assertRoundTrip(PhotoMeta.self, v2Package.appendingPathComponent("photos/\(n)"))
        }
        for n in try names("notes", ".json") {
            try assertRoundTrip(NoteMeta.self, v2Package.appendingPathComponent("notes/\(n)"))
        }
        let m = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: v2Package.appendingPathComponent("manifest.json")))
        let extra = try JSONDecoder().decode(CaptureV2File.self, from: Data(contentsOf: v2Package.appendingPathComponent("capture_v2.json")))
        XCTAssertEqual(extra.captureFeatures, [.mesh, .video, .scanFrame])
        XCTAssertEqual(extra.format, CaptureV2File.formatName)
        XCTAssertEqual(extra.formatVersion, CaptureV2File.currentVersion)
        XCTAssertEqual(m.files.first { $0.path.hasSuffix(".ply") }?.contentType, PackageFormat.contentType(forPath: "a.ply"))
        XCTAssertEqual(m.files.first { $0.path.hasSuffix(".jsonl") }?.contentType, PackageFormat.contentType(forPath: "a.jsonl"))
    }

    func testPoseRowsRoundTrip() throws {
        for n in try FileManager.default.contentsOfDirectory(atPath: v2Package.appendingPathComponent("video").path)
        where n.hasSuffix(".poses.jsonl") {
            let text = try String(contentsOf: v2Package.appendingPathComponent("video/\(n)"), encoding: .utf8)
            for line in text.split(separator: "\n") {
                let row = try JSONDecoder().decode(PoseRow.self, from: Data(line.utf8))
                let back = try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(row))
                let original = try JSONDecoder().decode(JSONValue.self, from: Data(line.utf8))
                XCTAssertEqual(back, original, diff(original, back))
            }
        }
    }

    /// D-30: photo/note v2 fields live in capture_v2.json, keyed by ID, with their own null reasons.
    func testPhotoAndNoteV2FieldsInCaptureV2File() throws {
        let extra = try JSONDecoder().decode(CaptureV2File.self, from: Data(contentsOf: v2Package.appendingPathComponent("capture_v2.json")))
        let p = try XCTUnwrap(extra.photos["IMG_001"])
        XCTAssertNil(p.scanPose); XCTAssertNil(p.position)
        XCTAssertEqual(Set(p.nullReasons.keys), ["scan_pose", "position"])
        let n = try XCTUnwrap(extra.notes["NOTE_001"])
        XCTAssertEqual(n.scanPose?.frameID, "SF-1")
        XCTAssertNil(n.position?.headingDeg)
        XCTAssertNotNil(n.nullReasons["position.heading_deg"])
        // The v2 sample's photos and notes are plain v0.1 records.
        for dir in ["photos", "notes"] {
            for name in try names(dir, ".json") {
                let text = try String(contentsOf: v2Package.appendingPathComponent("\(dir)/\(name)"), encoding: .utf8)
                XCTAssertFalse(text.contains("scan_pose") || text.contains("\"position"), name)
            }
        }
    }

    /// v1 photo, note and manifest encode exactly as before when the v2 fields are nil.
    func testV1RecordsUnchanged() throws {
        for (type, path): (Any.Type, String) in [(PhotoMeta.self, "photos/IMG_014.json"), (NoteMeta.self, "notes/NOTE_001.json"),
                                                 (Manifest.self, "manifest.json")] {
            let data = try Data(contentsOf: samplePackage.appendingPathComponent(path))
            let out: Data
            switch type {
            case is PhotoMeta.Type: out = try PackageJSON.encode(JSONDecoder().decode(PhotoMeta.self, from: data))
            case is NoteMeta.Type: out = try PackageJSON.encode(JSONDecoder().decode(NoteMeta.self, from: data))
            default: out = try PackageJSON.encode(JSONDecoder().decode(Manifest.self, from: data))
            }
            let text = String(decoding: out, as: UTF8.self)
            XCTAssertFalse(text.contains("scan_pose"), path)
            XCTAssertFalse(text.contains("\"position\""), path)
            XCTAssertFalse(text.contains("capture_features"), path)
            XCTAssertEqual(try JSONDecoder().decode(JSONValue.self, from: out), try JSONDecoder().decode(JSONValue.self, from: data))
        }
        // A capture_v2.json entry writes both keys, nulls as null, plus its null reasons.
        let e = V2Position(scanPose: ScanPose(frameID: "SF-1", transformM: Array(repeating: 0, count: 16)), position: nil,
                           nullReasons: ["position": "Not placed"])
        let o = try PackageJSON.tree(e).objectValue!
        XCTAssertEqual(o["position"], .null)
        XCTAssertNotNil(o["scan_pose"]?.objectValue)
        XCTAssertEqual(o["null_reasons"], .object(["position": .string("Not placed")]))
    }

    func testVisitDraftFromV1LoadsWithEmptyV2Fields() throws {
        let d = VisitDraft(visitID: "V20261218-M3SH8VD2", project: ProjectRef(projectNumber: "0000000001", address: "x (fictional)", jobType: .remodel),
                           engineer: EngineerRef(engineerID: "ENG-0007", name: "Sample"), startedAt: "2026-12-18T17:02:00Z",
                           device: Manifest.Device(model: "m", osVersion: "1", appVersion: "1", appBuild: "1"),
                           standinsActive: [], checklist: [], standardListVersion: "0.1",
                           fable: ChecklistFile.Fable(status: .standin, schemaVersion: nil), questions: nil)
        guard case .object(var o) = try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(d)) else { return XCTFail() }
        XCTAssertNotNil(o["meshes"])
        o["meshes"] = nil; o["videos"] = nil; o["scanFrames"] = nil; o["v2Positions"] = nil  // what a v1 app wrote
        let back = try JSONDecoder().decode(VisitDraft.self, from: JSONEncoder().encode(JSONValue.object(o)))
        XCTAssertEqual(back, d)
        XCTAssertEqual(back.meshes, []); XCTAssertEqual(back.videos, []); XCTAssertNil(back.scanFrames)
        XCTAssertEqual(back.v2Positions, [:])
    }

    func testV2ChangesApplyAndAreRefusedAfterSeal() throws {
        var d = VisitDraft(visitID: "V20261218-M3SH8VD2", project: ProjectRef(projectNumber: "0000000001", address: "x (fictional)", jobType: .remodel),
                           engineer: EngineerRef(engineerID: "ENG-0007", name: "Sample"), startedAt: "2026-12-18T17:02:00Z",
                           device: Manifest.Device(model: "m", osVersion: "1", appVersion: "1", appBuild: "1"),
                           standinsActive: [], checklist: [], standardListVersion: "0.1",
                           fable: ChecklistFile.Fable(status: .standin, schemaVersion: nil), questions: nil)
        let mesh = try JSONDecoder().decode(MeshMeta.self, from: Data(contentsOf: v2Package.appendingPathComponent("meshes/MESH-1.json")))
        let video = try JSONDecoder().decode(VideoMeta.self, from: Data(contentsOf: v2Package.appendingPathComponent("video/VID-1.json")))
        let frames = try JSONDecoder().decode(ScanFramesFile.self, from: Data(contentsOf: v2Package.appendingPathComponent("scan_frames.json")))
        try VisitChange.addMesh(mesh).apply(to: &d)
        try VisitChange.addMesh(mesh).apply(to: &d)  // same ID replaces
        try VisitChange.addVideo(video).apply(to: &d)
        try VisitChange.setScanFrames(frames).apply(to: &d)
        XCTAssertEqual(d.meshes, [mesh]); XCTAssertEqual(d.videos, [video]); XCTAssertEqual(d.scanFrames, frames)
        let placed = V2Position(scanPose: nil, position: nil, nullReasons: ["scan_pose": "No AR", "position": "No AR"])
        try VisitChange.setV2Position(recordID: "IMG_001", placed).apply(to: &d)
        XCTAssertEqual(d.v2Positions, ["IMG_001": placed])
        // Journal lines encode and decode.
        for c in [VisitChange.addMesh(mesh), .addVideo(video), .setScanFrames(frames), .removeMesh(id: "MESH-1"),
                  .setV2Position(recordID: "IMG_001", placed)] {
            XCTAssertEqual(try JSONDecoder().decode(VisitChange.self, from: JSONEncoder().encode(c)), c)
        }
        try VisitChange.removeMesh(id: "MESH-1").apply(to: &d)
        XCTAssertEqual(d.meshes, [])
        try VisitChange.seal(endedAt: "2026-12-18T18:00:00Z").apply(to: &d)
        XCTAssertThrowsError(try VisitChange.addMesh(mesh).apply(to: &d)) { XCTAssertEqual($0 as? VisitChangeError, .visitSealed) }
        XCTAssertThrowsError(try VisitChange.removeMesh(id: "MESH-1").apply(to: &d))
    }

    func testPackagePaths() {
        XCTAssertEqual(PackageFormat.scanFrames, "scan_frames.json")
        XCTAssertEqual(PackageFormat.captureV2, "capture_v2.json")
        XCTAssertEqual(PackageFormat.meshMeta("MESH-1"), "meshes/MESH-1.json")
        XCTAssertEqual(PackageFormat.meshUSDZ("MESH-1"), "meshes/MESH-1.usdz")
        XCTAssertEqual(PackageFormat.meshPLY("MESH-1"), "meshes/MESH-1.ply")
        XCTAssertEqual(PackageFormat.videoMeta("VID-1"), "video/VID-1.json")
        XCTAssertEqual(PackageFormat.videoFile("VID-1"), "video/VID-1.mov")
        XCTAssertEqual(PackageFormat.videoPoseLog("VID-1"), "video/VID-1.poses.jsonl")
        XCTAssertEqual(PackageFormat.contentType(forPath: "meshes/MESH-1.ply"), "application/x-ply")
        XCTAssertEqual(PackageFormat.contentType(forPath: "video/VID-1.poses.jsonl"), "application/x-ndjson")
        XCTAssertEqual(PackageFormat.contentType(forPath: "video/VID-1.mov"), "video/quicktime")
        XCTAssertTrue(ThermalLevel.fair < .serious)
        XCTAssertEqual([ThermalLevel.critical, .nominal, .serious].max(), .critical)
    }
}
