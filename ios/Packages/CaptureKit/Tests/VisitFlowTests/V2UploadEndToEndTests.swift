import Capture3D
import CaptureCore
import CaptureModels
import FloorPlan
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
@testable import VisitFlow

// V-A8/V-A9 end to end on Linux: the app core (assembler, upload queue, the real HTTPUploadTransport over URLSession)
// uploads a v2 visit with a 100 MiB made-up video through OUR REAL SERVER (server/scripts/e2e-server.ts: the app with
// every stand-in) into the local stand-in bucket. The app is killed after two chunks of the video and a fresh queue
// carries on from the offset storage reports. The stored package must pass the Python validator.
// Needs Node with the server's dependencies installed (`cd server && npm ci`); skipped otherwise (the Linux Swift CI
// job has no Node: the server side of this flow is also covered by server/test/resumable.test.ts).

private let e2eRepo: URL = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

/// Our server, started for one test.
final class E2EServer {
    let process = Process()
    let stdin = Pipe()
    let base: URL

    init(bucket: URL) throws {
        let serverDir = e2eRepo.appendingPathComponent("server")
        guard FileManager.default.fileExists(atPath: serverDir.appendingPathComponent("node_modules/.bin/tsx").path) else {
            throw XCTSkip("server dependencies not installed (cd server && npm ci)")
        }
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["node", "--import", "tsx", "scripts/e2e-server.ts", bucket.path]
        process.currentDirectoryURL = serverDir
        let out = Pipe()
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        process.standardInput = stdin
        do { try process.run() } catch { throw XCTSkip("node not available: \(error)") }
        var text = ""
        let deadline = Date().addingTimeInterval(60)
        while !text.contains("\n") && Date() < deadline {
            let chunk = out.fileHandleForReading.availableData
            if chunk.isEmpty { if !process.isRunning { break }; continue }
            text += String(decoding: chunk, as: UTF8.self)
        }
        guard let line = text.split(separator: "\n").first, line.hasPrefix("PORT "), let port = Int(line.dropFirst(5)) else {
            process.terminate()
            throw XCTSkip("the test server did not start (\(text))")
        }
        base = URL(string: "http://127.0.0.1:\(port)/v1")!
    }

    func stop() {
        try? stdin.fileHandleForWriting.close()
        if process.isRunning { process.terminate() }
        process.waitUntilExit()
    }
}

/// The real transport, "killed" (the connection dies) after `chunksBeforeKill` chunks; records every chunk's range.
final class KillableResumable: ResumableTransport, @unchecked Sendable {
    let inner: HTTPUploadTransport
    var chunksBeforeKill: Int?
    private let lock = NSLock()
    private(set) var ranges: [Range<Int64>] = []
    init(_ inner: HTTPUploadTransport, chunksBeforeKill: Int?) { self.inner = inner; self.chunksBeforeKill = chunksBeforeKill }
    func startResumable(visitID: String, file: FileToUpload) async throws -> ResumableSession {
        try await inner.startResumable(visitID: visitID, file: file)
    }
    func resumableStatus(visitID: String, uploadID: String) async throws -> ResumableSession {
        try await inner.resumableStatus(visitID: visitID, uploadID: uploadID)
    }
    func cancelResumable(visitID: String, uploadID: String) async throws {
        try await inner.cancelResumable(visitID: visitID, uploadID: uploadID)
    }
    func queryOffset(_ session: ResumableSession) async throws -> ChunkOutcome { try await inner.queryOffset(session) }
    func putChunk(fileAt url: URL, range: Range<Int64>, session: ResumableSession) async throws -> ChunkOutcome {
        let killNow: Bool = lock.withLock {
            if let n = chunksBeforeKill, ranges.count >= n { return true }
            ranges.append(range)
            return false
        }
        if killNow { throw URLError(.networkConnectionLost) }
        return try await inner.putChunk(fileAt: url, range: range, session: session)
    }
}

final class V2UploadEndToEndTests: XCTestCase {
    let MiB: Int64 = 1024 * 1024

    /// A 100 MiB made-up "video" (every MiB different), written in place.
    func writeFakeVideo(_ url: URL, bytes: Int64) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: url.path, contents: nil)
        let h = try FileHandle(forWritingTo: url)
        var block = Data(count: Int(MiB))
        for n in 0..<Int(bytes / MiB) {
            block[0] = UInt8(truncatingIfNeeded: n); block[4096] = UInt8(truncatingIfNeeded: n >> 8)
            h.write(block)
        }
        try h.close()
    }

    /// Scan frames, a tied mesh, the video with a pose log, and a positioned photo on top of the sample visit.
    func addV2(_ s: VisitSession, videoBytes: Int64) throws {
        var reg = ScanFrameRegistry(file: nil, projectNumber: "0000000001", visitID: s.visitID)
        let ext = reg.open(kind: .arSession, label: "Exterior walk (mesh and video)", startedAt: "2026-12-18T17:50:00Z")
        let truth = FrameMath.tieMatrix(plan: Transform2D(rotation: 0.4, translation: Vec2(3, 1)), verticalShiftM: 0.5)
        let pts = [Vec3(0, 0, 0), Vec3(6, 0, -2), Vec3(1, 0, -7)].map {
            ReferencePair3D(label: "corner", building: FrameMath.apply(truth, to: $0), session: $0)
        }
        try reg.tie(ext, try SharedFrame.solveTwoPoint(pts, buildingID: "B-1"))
        try s.apply(.setScanFrames(reg.file))
        let chunk = MeshBuffers(vertices: [0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 1], faces: [0, 2, 1, 0, 1, 3, 0, 3, 2, 1, 2, 3])
        let ply = try PlyWriter.write([chunk], frameID: ext, to: s.fileURL("meshes/MESH-1.ply"), fileSystem: RealFileSystem())
        try s.saveFile(Data("PLACEHOLDER usdz (test)".utf8), at: "meshes/MESH-1.usdz")
        try s.apply(.addMesh(try V2Records.meshMeta(
            id: "MESH-1", kind: .exterior, label: "Exterior walk", engineerID: "ENG-0007", startedAt: "2026-12-18T17:50:00Z",
            endedAt: "2026-12-18T17:56:00Z", roomID: nil, checklistItemIDs: [], scanFrameID: ext, scanFrameNullReason: nil,
            thermalMax: .fair, ply: ply, hasClassification: false, coverage: nil, coverageNullReason: "Not computed in this test",
            endedBecause: .stopped)))
        try writeFakeVideo(s.fileURL("video/VID-1.mov"), bytes: videoBytes)
        let w = try PoseLogWriter(url: s.fileURL("video/VID-1.poses.jsonl"), fileSystem: RealFileSystem())
        for i in 0..<12 {
            try w.append(PoseRow(i: i, tS: Double(i) / 30, tracking: .normal,
                                 transformM: [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0.1 * Double(i), 1.4, 0, 1]))
        }
        try w.close()
        try s.apply(.addVideo(try V2Records.videoMeta(
            id: "VID-1", engineerID: "ENG-0007", startedAt: "2026-12-18T17:52:00Z", endedAt: "2026-12-18T17:53:00Z",
            roomID: nil, checklistItemIDs: [], scanFrameID: ext, scanFrameNullReason: nil, thermalMax: .fair,
            recorded: VideoFormatOption(widthPx: 1920, heightPx: 1440, fps: 30), frameCount: 12, durationS: 0.4,
            codec: "hevc", intrinsics: nil, intrinsicsNullReason: "Not recorded in this test", endedBecause: .stopped,
            continuesVideoID: nil)))
        guard s.draft.photos.contains(where: { $0.id == "IMG_001" }) else { return XCTFail("sample photo") }
        let v2 = V2Records.position(pose: ScanPose(frameID: ext, transformM: FrameMath.identity), registry: reg,
                                    noPoseReason: V2Records.noARSessionReason)
        try s.apply(.setV2Position(recordID: "IMG_001", v2))
    }

    func testV2VisitWith100MiBVideoThroughOurServerKilledMidWay() async throws {
        let root = tempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let bucket = root.appendingPathComponent("bucket")
        let server = try E2EServer(bucket: bucket)
        defer { server.stop() }

        // Sign in with the stand-in Hub sign-in (made-up engineer, dev code of the test config).
        let api = HTTPServerAPI(baseURL: server.base, appVersion: "0.2.0-test", policy: .debug, accessToken: { nil })
        let tokens = try await api.verifyCode(email: "eng.one@example.invalid", code: "246810", deviceID: "test-device-1")
        let token = tokens.accessToken

        // The visit: the sample plus v2 captures, sealed and assembled.
        let store = VisitStore(root: root.appendingPathComponent("Visits"))
        let s = try store.create(try flowSampleDraft())
        for p in try flowSampleBinaries() {
            try s.importFile(from: e2eRepo.appendingPathComponent("samples/packages/0000000001/V20261218-K7Q2M9XA/\(p)"), to: p)
        }
        try addV2(s, videoBytes: 100 * MiB)
        let pkg = try PackageAssembler.sealAndAssemble(session: s, endedAt: "2026-12-18T18:01:00Z",
                                                       timeZone: TimeZone(identifier: "UTC")!)
        XCTAssertTrue(pkg.files.contains { $0.path == PackageFormat.captureV2 })
        let extra = try JSONDecoder().decode(CaptureV2File.self, from: Data(contentsOf: pkg.fileURL(PackageFormat.captureV2)))
        XCTAssertEqual(extra.captureFeatures, [.mesh, .video, .scanFrame])

        let http = HTTPUploadTransport(baseURL: server.base, appVersion: "0.2.0-test", policy: .debug, accessToken: { token })
        // Life 1: killed after two chunks of the video.
        let first = KillableResumable(http, chunksBeforeKill: 2)
        let q1 = UploadQueue(visitsRoot: store.root, transport: http, random: SystemRandom(), resumable: first)
        try await q1.enqueue(pkg)
        let s1 = await q1.run(visitID: s.visitID)
        XCTAssertEqual(s1?.lastError, .uploadNetwork)
        let disk = try XCTUnwrap(UploadQueueFile.load(visitFolder: store.visitFolder(s.visitID), fileSystem: RealFileSystem()))
        XCTAssertEqual(disk.files.first { $0.file.path == "video/VID-1.mov" }?.resumable?.committedBytes, 32 * MiB)
        XCTAssertNil(disk.files.first { $0.file.path == "photos/IMG_001.jpg" }?.resumable, "small files: v1 single PUT")

        // Life 2: a fresh queue asks storage how far it got and carries on from there.
        let second = KillableResumable(http, chunksBeforeKill: nil)
        let q2 = UploadQueue(visitsRoot: store.root, transport: http, random: SystemRandom(), resumable: second)
        let s2 = await q2.run(visitID: s.visitID, ignoringBackoff: true)
        XCTAssertEqual(s2?.phase, .uploaded, "\(String(describing: s2))")
        XCTAssertEqual(first.ranges.map(\.lowerBound), [0, 16 * MiB])
        XCTAssertEqual(second.ranges.first?.lowerBound, 32 * MiB, "resumed from storage's offset, not from 0")
        XCTAssertEqual(second.ranges.last?.upperBound, 100 * MiB)

        // The stored package (manifest written by our server) passes the validator.
        let stored = bucket.appendingPathComponent("0000000001").appendingPathComponent(s.visitID)
        XCTAssertTrue(FileManager.default.fileExists(atPath: stored.appendingPathComponent("manifest.json").path))
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        p.arguments = ["python3", e2eRepo.appendingPathComponent("tools/validator/validate_package.py").path, stored.path,
                       "--questions", e2eRepo.appendingPathComponent("samples/site_questions_SAMPLE_v2.json").path]
        let pipe = Pipe()
        p.standardOutput = pipe; p.standardError = pipe
        try p.run()
        let out = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit()
        XCTAssertEqual(p.terminationStatus, 0, out)
        let video = try FileManager.default.attributesOfItem(atPath: stored.appendingPathComponent("video/VID-1.mov").path)
        XCTAssertEqual((video[.size] as? NSNumber)?.int64Value, 100 * MiB)
    }
}
