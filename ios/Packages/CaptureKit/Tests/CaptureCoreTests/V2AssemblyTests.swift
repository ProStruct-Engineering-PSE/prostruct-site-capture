import Capture3D
import CaptureModels
import FloorPlan
import Foundation
import XCTest
@testable import CaptureCore

/// v2 visits (fake device inputs: made-up mesh numbers, placeholder .usdz/.mov bytes, a written pose log) assembled
/// into packages that the Python validator accepts; v1 visits unchanged.
final class V2AssemblyTests: XCTestCase {
    var root: URL!
    let utc = TimeZone(identifier: "UTC")!
    override func setUp() { root = tempDir() }
    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    func endedAt() throws -> String {
        try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: samplePackage.appendingPathComponent("manifest.json"))).endedAt
    }

    func sampleSession(_ store: VisitStore) throws -> VisitSession {
        let s = try store.create(try sampleDraft())
        for path in try sampleBinaries() { try s.importFile(from: samplePackage.appendingPathComponent(path), to: path) }
        return s
    }

    // A made-up exterior session tie: 90° turn, building = session shifted by (6, -2), floor 0.7 m below.
    static let truth = FrameMath.tieMatrix(plan: Transform2D(rotation: .pi / 2, translation: Vec2(6, -2)), verticalShiftM: 0.7)

    /// Adds two mesh scans (one tied, one not), a video with its pose log, scan frames and positioned photos.
    func addV2Captures(_ s: VisitSession) throws {
        var reg = ScanFrameRegistry(file: s.draft.scanFrames, projectNumber: "0000000001", visitID: s.visitID)
        let ext = reg.open(kind: .arSession, label: "Exterior walk (mesh and video)", startedAt: "2026-12-18T17:50:00Z")
        let crawl = reg.open(kind: .arSession, label: "Crawl space", startedAt: "2026-12-18T17:31:00Z")
        let corners = [Vec3(0, 0, 0), Vec3(8, 0, -1), Vec3(1, 0, -9)].enumerated().map { k, sp in
            ReferencePair3D(label: "corner \(k)", building: FrameMath.apply(Self.truth, to: sp), session: sp)
        }
        try reg.tie(ext, try SharedFrame.solveTwoPoint(corners, buildingID: "B-1"))
        try reg.markUntied(crawl, reason: "Could not relocalise in the crawl space and no reference point was visible")
        try s.apply(.setScanFrames(reg.file))

        // Mesh 1 (exterior, tied).
        let chunk = MeshBuffers(vertices: [0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 1], faces: [0, 2, 1, 0, 1, 3, 0, 3, 2, 1, 2, 3],
                                classification: [1, 1, 2, 3])
        var grid = CoverageGrid(minVerticesPerCell: 1)
        grid.add(vertices: chunk.vertices)
        let id1 = V2Records.nextMeshID(in: s.draft, fileExists: s.hasFile)
        XCTAssertEqual(id1, "MESH-1")
        let ply1 = try PlyWriter.write([chunk], frameID: ext, to: s.fileURL(PackageFormat.meshPLY(id1)), fileSystem: RealFileSystem())
        try s.saveFile(Data("PLACEHOLDER usdz (test, not a real capture)".utf8), at: PackageFormat.meshUSDZ(id1))
        try s.apply(.addMesh(try V2Records.meshMeta(
            id: id1, kind: .exterior, label: "Exterior walk, all four sides", engineerID: "ENG-0007",
            startedAt: "2026-12-18T17:50:00Z", endedAt: "2026-12-18T17:56:00Z", roomID: nil, checklistItemIDs: ["BLD-1"],
            scanFrameID: ext, scanFrameNullReason: nil, thermalMax: .fair, ply: ply1, hasClassification: true,
            coverage: grid.summary, coverageNullReason: nil, endedBecause: .stopped)))

        // Mesh 2 (crawl space, untied frame, no coverage).
        let id2 = V2Records.nextMeshID(in: s.draft, fileExists: s.hasFile)
        let ply2 = try PlyWriter.write([chunk], frameID: crawl, to: s.fileURL(PackageFormat.meshPLY(id2)), fileSystem: RealFileSystem())
        try s.saveFile(Data("PLACEHOLDER usdz 2 (test)".utf8), at: PackageFormat.meshUSDZ(id2))
        try s.apply(.addMesh(try V2Records.meshMeta(
            id: id2, kind: .crawlspace, label: "Crawl space from the hatch", engineerID: "ENG-0007",
            startedAt: "2026-12-18T17:31:00Z", endedAt: "2026-12-18T17:35:00Z", roomID: nil, checklistItemIDs: [],
            scanFrameID: crawl, scanFrameNullReason: nil, thermalMax: .nominal, ply: ply2, hasClassification: true,
            coverage: nil, coverageNullReason: "Too dark for a useful coverage grid", endedBecause: .thermal)))

        // Video with one pose per frame.
        let vid = V2Records.nextVideoID(in: s.draft, fileExists: s.hasFile)
        try s.saveFile(Data("PLACEHOLDER mov (test, not a real video)".utf8), at: PackageFormat.videoFile(vid))
        let writer = try PoseLogWriter(url: s.fileURL(PackageFormat.videoPoseLog(vid)), fileSystem: RealFileSystem())
        for i in 0..<12 {
            if i == 8 {
                try writer.append(PoseRow(i: i, tS: Double(i) / 30, tracking: .notAvailable, transformM: nil,
                                          nullReason: "Tracking lost (camera covered)"))
            } else {
                try writer.append(PoseRow(i: i, tS: Double(i) / 30, tracking: i == 5 ? .limited : .normal,
                                          trackingReason: i == 5 ? .excessiveMotion : nil,
                                          transformM: [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0.1 * Double(i), 1.4, 0, 1]))
            }
        }
        try writer.close()
        try s.apply(.addVideo(try V2Records.videoMeta(
            id: vid, engineerID: "ENG-0007", startedAt: "2026-12-18T17:52:00Z", endedAt: "2026-12-18T17:53:00Z",
            roomID: nil, checklistItemIDs: ["BLD-1"], scanFrameID: ext, scanFrameNullReason: nil, thermalMax: .fair,
            recorded: VideoFormatOption(widthPx: 1920, heightPx: 1440, fps: 30), frameCount: 12, durationS: 0.4,
            codec: "hevc", intrinsics: CameraIntrinsics(fxPx: 1450, fyPx: 1450, cxPx: 960, cyPx: 720),
            intrinsicsNullReason: nil, endedBecause: .stopped, continuesVideoID: nil)))

        // Two photos taken during the exterior scan (positioned), one in the crawl space (pose, no position).
        let poses: [(String, ScanPose)] = [
            ("IMG_001", ScanPose(frameID: ext, transformM: [0, 0, -1, 0, 0, 1, 0, 0, 1, 0, 0, 0, 2, 1.5, -3, 1])),
            ("IMG_002", ScanPose(frameID: ext, transformM: [1, 0, 0, 0, 0, 0, -1, 0, 0, 1, 0, 0, 4, 1.2, -1, 1])),
            ("IMG_010", ScanPose(frameID: crawl, transformM: FrameMath.identity)),
        ]
        for (pid, pose) in poses {
            guard s.draft.photos.contains(where: { $0.id == pid }) else { return XCTFail(pid) }
            let v2 = V2Records.position(pose: pose, registry: reg, noPoseReason: V2Records.noARSessionReason)
            try s.apply(.setV2Position(recordID: pid, v2))
        }
        var prog = s.draft.progress["BLD-1"] ?? ItemProgress(status: .done)
        prog.captures += [id1, vid]
        try s.apply(.setItemProgress(itemID: "BLD-1", progress: prog))
    }

    func testV2VisitAssemblesAndPassesThePythonValidator() throws {
        let log = AppLog(directory: root.appendingPathComponent("Logs"))
        let store = VisitStore(root: root.appendingPathComponent("Visits"), log: log)
        let s = try sampleSession(store)
        try addV2Captures(s)
        XCTAssertEqual(PackageChecker.check(draft: s.draft, fileExists: s.hasFile), [])
        let pkg = try PackageAssembler.sealAndAssemble(session: s, endedAt: try endedAt(), timeZone: utc)
        let (code, out) = try runValidator(pkg.directory)
        XCTAssertEqual(code, 0, out)
        XCTAssertEqual(try captureV2(pkg).captureFeatures, [.mesh, .video, .scanFrame])
        let paths = Set(pkg.manifest.files.map(\.path))
        for p in ["capture_v2.json", "scan_frames.json", "meshes/MESH-1.json", "meshes/MESH-1.usdz", "meshes/MESH-1.ply", "meshes/MESH-2.ply",
                  "video/VID-1.json", "video/VID-1.mov", "video/VID-1.poses.jsonl"] {
            XCTAssertTrue(paths.contains(p), p)
        }
        // Every file listed with its real size and SHA-256 (and MD5 for the upload).
        for f in pkg.files {
            let data = try Data(contentsOf: pkg.fileURL(f.path))
            XCTAssertEqual(f.sha256, Digest.hex(SHA256Hasher.hash(data)), f.path)
            XCTAssertEqual(f.md5Base64, Digest.base64(MD5Hasher.hash(data)), f.path)
            XCTAssertEqual(f.bytes, Int64(data.count), f.path)
        }
        XCTAssertEqual(pkg.manifest.files.first { $0.path == "meshes/MESH-1.ply" }?.contentType, "application/x-ply")
        XCTAssertEqual(pkg.manifest.files.first { $0.path == "video/VID-1.poses.jsonl" }?.contentType, "application/x-ndjson")
        // Photos without an AR position got both fields null with a reason (scan_frame is listed), in capture_v2.json.
        let extra = try captureV2(pkg)
        let other = try XCTUnwrap(extra.photos["IMG_011"])
        XCTAssertNil(other.scanPose); XCTAssertNil(other.position)
        XCTAssertEqual(other.nullReasons["scan_pose"], V2Package.noPositionRecordedReason)
        XCTAssertNotNil(extra.photos["IMG_001"]?.position)
        // D-30: the photo and note JSON stay exactly v0.1, and the v0.1-era validator accepts the whole package.
        try assertV01Files(pkg)
        // The log names the features, never a position or a transform.
        let entry = log.pendingEntries().last { $0.event == .packageAssembled }
        XCTAssertEqual(entry?.fields["capture_features"], .string("mesh,video,scan_frame"))
    }

    func testOnlyFeaturesPresentAreListed() throws {
        let s = try sampleSession(VisitStore(root: root))
        // Only a video, no frames, no positions: capture_features is ["video"].
        try s.saveFile(Data("PLACEHOLDER mov".utf8), at: "video/VID-1.mov")
        try PoseLog.write([PoseRow(i: 0, tS: 0, tracking: .notAvailable, transformM: nil, nullReason: "Tracking not started")],
                          to: s.fileURL("video/VID-1.poses.jsonl"), fileSystem: RealFileSystem())
        try s.apply(.addVideo(try V2Records.videoMeta(
            id: "VID-1", engineerID: "ENG-0007", startedAt: "2026-12-18T17:52:00Z", endedAt: "2026-12-18T17:53:00Z",
            roomID: nil, checklistItemIDs: [], scanFrameID: nil, scanFrameNullReason: "Recorded without a scan frame",
            thermalMax: .nominal, recorded: VideoFormatOption(widthPx: 1920, heightPx: 1440, fps: 30), frameCount: 1,
            durationS: 0.1, codec: "hevc", intrinsics: nil, intrinsicsNullReason: "Not reported", endedBecause: .stopped,
            continuesVideoID: nil)))
        let pkg = try PackageAssembler.sealAndAssemble(session: s, endedAt: try endedAt(), timeZone: utc)
        XCTAssertEqual(try captureV2(pkg).captureFeatures, [.video])
        XCTAssertEqual(try captureV2(pkg).photos, [:])
        XCTAssertFalse(pkg.manifest.files.contains { $0.path == "scan_frames.json" })
        let (code, out) = try runValidator(pkg.directory)
        XCTAssertEqual(code, 0, out)
    }

    /// Photos and notes taken before the visit's first scan frame were saved as plain v0.1 records (no scan_pose, no
    /// position: the app only adds them once the visit has scan frames). When a frame is opened later, the package uses
    /// the shared frame and docs/PACKAGE_SCHEMA.md §7.6 needs both fields on every photo and note: the assembler writes
    /// them null with a reason, the Swift checker accepts the draft and the Python validator the package.
    func testPhotosAndNotesBeforeTheFirstScanFrameGetNullWithReason() throws {
        let s = try sampleSession(VisitStore(root: root))
        let early = try XCTUnwrap(s.draft.photos.first)
        let earlyNote = try XCTUnwrap(s.draft.notes.first)
        XCTAssertNil(s.draft.v2Positions[early.id])
        XCTAssertNil(s.draft.v2Positions[earlyNote.id])
        XCTAssertNil(s.draft.scanFrames)

        // The first AR session starts after them (made-up frame, never placed).
        var reg = ScanFrameRegistry(file: s.draft.scanFrames, projectNumber: "0000000001", visitID: s.visitID)
        let sf = reg.open(kind: .arSession, label: "Attic (after the first photos)", startedAt: "2026-12-18T17:40:00Z")
        try s.apply(.setScanFrames(reg.file))
        // A later photo in that frame: scan_pose kept, position null with the registry's reason (frame not placed).
        let later = try XCTUnwrap(s.draft.photos.last)
        XCTAssertNotEqual(later.id, early.id)
        let v2 = V2Records.position(pose: ScanPose(frameID: sf, transformM: FrameMath.identity), registry: reg,
                                    noPoseReason: V2Records.noARSessionReason)
        try s.apply(.setV2Position(recordID: later.id, v2))

        XCTAssertEqual(PackageChecker.check(draft: s.draft, fileExists: s.hasFile), [])
        let pkg = try PackageAssembler.sealAndAssemble(session: s, endedAt: try endedAt(), timeZone: utc)
        let extra = try captureV2(pkg)
        XCTAssertEqual(extra.captureFeatures, [.scanFrame])
        let (code, out) = try runValidator(pkg.directory)
        XCTAssertEqual(code, 0, out)
        try assertV01Files(pkg)

        let photo = try XCTUnwrap(extra.photos[early.id])
        XCTAssertNil(photo.scanPose); XCTAssertNil(photo.position)
        XCTAssertEqual(photo.nullReasons["scan_pose"], V2Package.noPositionRecordedReason)
        XCTAssertEqual(photo.nullReasons["position"], V2Package.noPositionRecordedReason)
        let note = try XCTUnwrap(extra.notes[earlyNote.id])
        XCTAssertNil(note.scanPose); XCTAssertNil(note.position)
        XCTAssertEqual(note.nullReasons["scan_pose"], V2Package.noPositionRecordedReason)
        XCTAssertEqual(note.nullReasons["position"], V2Package.noPositionRecordedReason)
        // Both keys are written as JSON null (not left out), as §7.6 asks.
        let raw = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: pkg.fileURL(PackageFormat.captureV2)))
        guard case .object(let fields) = raw.objectValue?["notes"]?.objectValue?[earlyNote.id] else { return XCTFail("note entry") }
        XCTAssertEqual(fields["scan_pose"], .null)
        XCTAssertEqual(fields["position"], .null)
        let placed = try XCTUnwrap(extra.photos[later.id])
        XCTAssertEqual(placed.scanPose?.frameID, sf)
        XCTAssertNil(placed.position)
        XCTAssertNotNil(placed.nullReasons["position"])
    }

    /// A visit without v2 captures assembles exactly as in v1: no v2 keys, no v2 files, same bytes for every file.
    func testV1VisitUnchanged() throws {
        let s = try sampleSession(VisitStore(root: root))
        let pkg = try PackageAssembler.sealAndAssemble(session: s, endedAt: try endedAt(), timeZone: utc)
        XCTAssertFalse(pkg.files.contains { $0.path == PackageFormat.captureV2 })
        XCTAssertEqual(try RealFileSystem().allFiles(under: pkg.directory), try RealFileSystem().allFiles(under: samplePackage))
        for path in try RealFileSystem().allFiles(under: pkg.directory) {
            let ours = try Data(contentsOf: pkg.fileURL(path))
            if path.hasSuffix(".json") && !path.hasPrefix("scans/") {
                let text = String(decoding: ours, as: UTF8.self)
                for key in ["scan_pose", "capture_features", "scan_frames"] { XCTAssertFalse(text.contains(key), "\(path) \(key)") }
                // v2's photo/note "position" lives in capture_v2.json only. (structure.json has a round 3 field of the
                // same name, a member's place in words, so only photos and notes are checked for it.)
                if path.hasPrefix("photos/") || path.hasPrefix("notes/") { XCTAssertFalse(text.contains("\"position\""), path) }
                // (manifest.json lists checksums of Swift-formatted JSON; the sample's JSON is Python-formatted.)
                if path == "manifest.json" { continue }
                XCTAssertEqual(try JSONDecoder().decode(JSONValue.self, from: ours),
                               try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: samplePackage.appendingPathComponent(path))), path)
            } else {
                XCTAssertEqual(ours, try Data(contentsOf: samplePackage.appendingPathComponent(path)), path)
            }
        }
        // Each JSON file is byte-for-byte what PackageJSON wrote for the v1 records.
        let photo = try JSONDecoder().decode(PhotoMeta.self, from: Data(contentsOf: samplePackage.appendingPathComponent("photos/IMG_014.json")))
        XCTAssertEqual(try Data(contentsOf: pkg.fileURL("photos/IMG_014.json")), try PackageJSON.encode(photo))
    }

    /// Killed while saving a mesh: the PLY still in files/.tmp is cleared, never journaled; files renamed into place but
    /// not journaled are kept and listed as recovered, and their ID is not reused.
    func testDevice_killDuringMeshSave() throws {
        let visits = root.appendingPathComponent("Visits")
        let fs = FaultyFileSystem()
        let s = try VisitStore(root: visits, fileSystem: fs).create(try emptySampleDraft())
        let chunk = MeshBuffers(vertices: [0, 0, 0, 1, 0, 0, 0, 1, 0], faces: [0, 1, 2])
        fs.inject(.crashBeforeRename, onPathContaining: "MESH-1.ply")
        XCTAssertThrowsError(try PlyWriter.write([chunk], frameID: nil, to: s.fileURL("meshes/MESH-1.ply"), fileSystem: fs))
        let r1 = try VisitStore(root: visits).open(visitID: s.visitID)
        XCTAssertGreaterThanOrEqual(r1.recovery.tempFilesDeleted, 1)
        XCTAssertEqual(r1.orphanFiles, [])
        XCTAssertEqual(r1.draft.meshes, [])
        XCTAssertFalse(r1.hasFile("meshes/MESH-1.ply"))

        // Second kill: both files in place, the journal line never written.
        _ = try PlyWriter.write([chunk], frameID: nil, to: r1.fileURL("meshes/MESH-1.ply"), fileSystem: RealFileSystem())
        try r1.saveFile(Data("PLACEHOLDER usdz".utf8), at: "meshes/MESH-1.usdz")
        // A world map is local working data: never an orphan.
        try r1.saveFile(Data("PLACEHOLDER world map".utf8), at: "worldmaps/SF-1.arworldmap")
        let log = AppLog(directory: root.appendingPathComponent("Logs"))
        let r2 = try VisitStore(root: visits, log: log).open(visitID: s.visitID)
        XCTAssertEqual(r2.orphanFiles, ["meshes/MESH-1.ply", "meshes/MESH-1.usdz"])
        XCTAssertTrue(events(log).contains(.storeOrphanFile))
        XCTAssertEqual(V2Records.nextMeshID(in: r2.draft, fileExists: r2.hasFile), "MESH-2")
        XCTAssertThrowsError(try r2.saveFile(Data("x".utf8), at: "meshes/MESH-1.usdz")) { XCTAssertTrue($0 is OrphanFileProtected) }
    }

    /// Killed while recording: the .mov (fragmented, fake here) and the pose log with a torn last line are kept as
    /// recovered files; recovery (as VideoRecovery does on the iPad) reconciles the rows to the real frame count and the
    /// sealed package passes the validator.
    func testDevice_killDuringVideo() throws {
        let visits = root.appendingPathComponent("Visits")
        let s = try sampleSession(VisitStore(root: visits))
        let movPath = PackageFormat.videoFile("VID-1"), logPath = PackageFormat.videoPoseLog("VID-1")
        try s.saveFile(Data("PLACEHOLDER fragmented mov (test)".utf8), at: movPath)
        let w = try PoseLogWriter(url: s.fileURL(logPath), fileSystem: RealFileSystem())
        for i in 0..<40 {
            try w.append(PoseRow(i: i, tS: Double(i) / 30, tracking: .normal,
                                 transformM: [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, Double(i) * 0.01, 1.4, 0, 1]))
        }
        // The app dies: rows 30..39 were never flushed, and a half line reached the disk.
        let h = try FileHandle(forWritingTo: s.fileURL(logPath))
        h.seekToEndOfFile(); h.write(Data(#"{"i":30,"t_s":1.0,"trac"#.utf8)); try h.close()

        let r = try VisitStore(root: visits).open(visitID: s.visitID)
        XCTAssertEqual(Set(r.orphanFiles), [movPath, logPath])
        // Recovery: the fake reader counted 35 frames in the playable part of the file.
        let frameCount = 35
        let read = try PoseLog.read(url: r.fileURL(logPath), fileSystem: RealFileSystem())
        XCTAssertTrue(read.tornTail)
        XCTAssertEqual(read.rows.count, 30)
        let rows = PoseLog.reconcile(read.rows, frameCount: frameCount, fps: 30)
        try PoseLog.write(rows, to: r.fileURL(logPath), fileSystem: RealFileSystem())
        try r.apply(.addVideo(try V2Records.videoMeta(
            id: "VID-1", engineerID: "ENG-0007", startedAt: "2026-12-18T17:52:00Z", endedAt: "2026-12-18T17:53:00Z",
            roomID: nil, checklistItemIDs: [], scanFrameID: nil, scanFrameNullReason: "Recovered after the app stopped",
            thermalMax: .nominal, recorded: VideoFormatOption(widthPx: 1920, heightPx: 1440, fps: 30),
            frameCount: frameCount, durationS: Double(frameCount) / 30, codec: "hevc", intrinsics: nil,
            intrinsicsNullReason: "Not saved before the app stopped", endedBecause: .appKilledRecovered,
            continuesVideoID: nil)))
        r.markOrphanAttached(movPath); r.markOrphanAttached(logPath)
        XCTAssertEqual(r.orphanFiles, [])
        let pkg = try PackageAssembler.sealAndAssemble(session: r, endedAt: try endedAt(), timeZone: utc)
        let (code, out) = try runValidator(pkg.directory)
        XCTAssertEqual(code, 0, out)
        XCTAssertEqual(try PoseLog.read(url: pkg.fileURL(logPath), fileSystem: RealFileSystem()).rows.count, frameCount)
    }

    // MARK: the Swift checker catches v2 problems before seal

    func testCheckerFindsV2Problems() throws {
        let s = try sampleSession(VisitStore(root: root))
        try addV2Captures(s)
        var d = s.draft
        func problems(_ edit: (inout VisitDraft) -> Void) -> [String] {
            var copy = d
            edit(&copy)
            return PackageChecker.check(draft: copy, fileExists: s.hasFile)
        }
        XCTAssertEqual(problems { _ in }, [])
        XCTAssertTrue(problems { $0.meshes[0].scanFrameID = "SF-9" }.contains("mesh MESH-1: scan frame 'SF-9' is not in scan_frames.json"))
        XCTAssertTrue(problems { $0.meshes[0].nullReasons = ["x_y": "nope"] }.contains("mesh MESH-1: null_reasons names unknown field 'x_y'"))
        XCTAssertTrue(problems { $0.videos[0].continuesVideoID = "VID-1" }.contains { $0.contains("continues_video_id") })
        XCTAssertTrue(problems { $0.videos[0].frameCount = 100 }.contains { $0.contains("more than 30.0 fps allows") })
        XCTAssertTrue(problems { $0.progress["BLD-1"]?.captures.append("MESH-7") }
            .contains("checklist BLD-1: capture 'MESH-7' is not in this visit"))
        XCTAssertTrue(problems { $0.scanFrames?.frames[1].nullReasons = [:] }.contains("scan frame SF-2: 'to_building' is null without a reason"))
        XCTAssertTrue(problems {
            $0.scanFrames?.frames[1].toBuilding = SharedFrame.referenceTie(buildingID: "B-1", origin: .identity, floorYM: 0)
            $0.scanFrames?.frames[1].nullReasons = [:]
            $0.scanFrames?.frames[0].toBuilding = SharedFrame.referenceTie(buildingID: "B-1", origin: .identity, floorYM: 0)
        }.contains { $0.contains("already has reference frame") })
        XCTAssertTrue(problems { $0.scanFrames?.frames[0].toBuilding?.transformM = FrameMath.identity }
            .contains { $0.contains("transform_m must only turn about the vertical") })
        // A position that no longer matches its pose.
        let i = d.photos.firstIndex { $0.id == "IMG_001" }!
        XCTAssertNotNil(d.photos.firstIndex { $0.id == "IMG_001" })
        XCTAssertTrue(problems { $0.v2Positions["IMG_001"]?.position?.xFt += 1 }.contains("photo IMG_001: position differs from pose and frame"))
        XCTAssertTrue(problems { $0.v2Positions["IMG_001"]?.nullReasons["position"] = "stray reason" }
            .contains("IMG_001: reason given for 'position', which has a value"))
        // A blank reason is refused like everywhere (review C).
        XCTAssertTrue(problems { $0.v2Positions["IMG_010"]?.nullReasons["position"] = "    " }
            .contains("IMG_010: 'position' is null without a reason"))
        XCTAssertTrue(problems { $0.v2Positions["IMG_010"]?.nullReasons["position.x_ft"] = "Not sure" }
            .contains("IMG_010: null_reasons names unknown field 'position.x_ft'"))
        // A photo's own null_reasons never carries v2 keys any more (D-30).
        XCTAssertTrue(problems { $0.photos[i].nullReasons["scan_pose"] = "stray" }
            .contains("IMG_001: null_reasons names unknown field 'scan_pose'"))
        // Missing mesh file.
        try FileManager.default.removeItem(at: s.fileURL("meshes/MESH-2.usdz"))
        XCTAssertTrue(problems { _ in }.contains { $0.contains("meshes/MESH-2.usdz' is missing") })
        d.meshes.removeAll()
    }
}
