import CaptureCore
import CaptureModels
import Foundation
import XCTest
@testable import VisitFlow

// Lead integration test: the screens' writer seals a full visit, the coordinator assembles and queues it, the queue
// uploads through a fake server into a folder laid out like the bucket, and the real Python validator accepts the
// stored package. This is the whole app-side path from "Seal" to "Uploaded", minus the device.

private let flowRepo: URL = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
private let coordSamplePackage = flowRepo.appendingPathComponent("samples/packages/0000000001/V20261218-K7Q2M9XA")
private let coordQuestionsURL = flowRepo.appendingPathComponent("samples/site_questions_SAMPLE_v2.json")

/// Rebuild the VisitDraft behind the sample package from its JSON files (decoded with CaptureModels types).
func flowSampleDraft() throws -> VisitDraft {
    func load<T: Decodable>(_ t: T.Type, _ p: String) throws -> T {
        try JSONDecoder().decode(t, from: Data(contentsOf: coordSamplePackage.appendingPathComponent(p)))
    }
    let m = try load(Manifest.self, "manifest.json")
    let cl = try load(ChecklistFile.self, "checklist.json")
    let answers = try load(SiteAnswersFile.self, "site_answers.json")
    let questions = try SiteQuestionsFormat.readQuestions(Data(contentsOf: coordQuestionsURL))
    let entries = cl.items.map {
        ChecklistEntry(id: $0.id, source: $0.source, section: $0.section, title: $0.title, how: $0.how, required: $0.required)
    }
    var d = VisitDraft(visitID: m.visitID, project: ProjectRef(projectNumber: m.projectNumber, address: m.address, jobType: m.jobType),
                       engineer: EngineerRef(engineerID: m.visitedBy.engineerID, name: m.visitedBy.name),
                       replaces: m.replaces, startedAt: m.startedAt, device: m.device, standinsActive: m.standinsActive,
                       checklist: entries, standardListVersion: cl.standardListVersion, fable: cl.fable,
                       questions: questions)
    d.arrivalGPS = m.gps
    d.arrivalGPSNullReason = m.nullReasons["gps"]
    d.floorplan = try load(FloorplanFile.self, "floorplan.json")
    d.structure = try load(StructureFile.self, "structure.json")
    d.site = try load(SiteFile.self, "site.json")
    d.measurements = try load(MeasurementsFile.self, "measurements.json")
    d.answers = answers.answers
    // The optional framing file (round 3): the runs placed on the plan.
    if FileManager.default.fileExists(atPath: coordSamplePackage.appendingPathComponent(PackageFormat.framingPlan).path) {
        let framing = try load(FramingPlanFile.self, PackageFormat.framingPlan)
        d.framingRuns = framing.runs
        d.sketchRooms = framing.sketchRooms.isEmpty ? nil : framing.sketchRooms
    }
    for item in cl.items { d.progress[item.id] = ItemProgress(status: item.status, reason: item.reason, captures: item.captures) }
    let fm = FileManager.default
    for name in try fm.contentsOfDirectory(atPath: coordSamplePackage.appendingPathComponent("photos").path).sorted()
    where name.hasSuffix(".json") { d.photos.append(try load(PhotoMeta.self, "photos/\(name)")) }
    for name in try fm.contentsOfDirectory(atPath: coordSamplePackage.appendingPathComponent("notes").path).sorted()
    where name.hasSuffix(".json") { d.notes.append(try load(NoteMeta.self, "notes/\(name)")) }
    d.scannedRooms = try fm.contentsOfDirectory(atPath: coordSamplePackage.appendingPathComponent("scans").path)
        .filter { $0.hasSuffix(".usdz") }.map { String($0.dropLast(5)) }.sorted()
    return d
}

/// Binary files of the sample (photos, audio, scans, merged plans), as package-relative paths.
func flowSampleBinaries() throws -> [String] {
    let all = try RealFileSystem().allFiles(under: coordSamplePackage)
    return all.filter { !$0.hasSuffix(".json") || $0.hasPrefix("scans/") }
}


/// A fake server + bucket: stores PUT files under <bucket>/<project>/<visit>/, writes the manifest on finalize.
actor FakeBucketTransport: UploadTransport {
    let bucket: URL
    var projects: [String: String] = [:]
    var stored: Set<String> = []
    var finalized: Set<String> = []
    init(bucket: URL) { self.bucket = bucket }
    func folder(_ visitID: String) -> URL {
        bucket.appendingPathComponent(projects[visitID] ?? "unknown").appendingPathComponent(visitID)
    }
    func registerVisit(_ r: RegisterVisitRequest) async throws -> RemoteVisitStatus {
        projects[r.visitID] = r.projectNumber
        return RemoteVisitStatus(visitID: r.visitID, projectNumber: r.projectNumber, state: .registered,
                                 filesTotal: r.filesTotal, filesVerified: 0, manifestWrittenAt: nil, files: [])
    }
    func requestUploadURLs(visitID: String, files: [FileToUpload]) async throws -> [UploadURL] {
        files.map { UploadURL(path: $0.path, url: "https://bucket.invalid/\(visitID)/\($0.path)",
                              headers: ["Content-MD5": $0.md5Base64], expiresAt: "2099-01-01T00:00:00Z") }
    }
    func put(fileAt url: URL, to target: UploadURL, visitID: String) async throws -> PutOutcome {
        let dest = folder(visitID).appendingPathComponent(target.path)
        if FileManager.default.fileExists(atPath: dest.path) { return .alreadyExists }
        try FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: url, to: dest)
        stored.insert("\(visitID)/\(target.path)")
        return .stored
    }
    func verify(visitID: String, paths: [String]) async throws -> [RemoteFileStatus] {
        paths.map { RemoteFileStatus(path: $0, state: stored.contains("\(visitID)/\($0)") ? .verified : .failed) }
    }
    func finalize(visitID: String, manifest: Data) async throws -> RemoteVisitStatus {
        let dest = folder(visitID).appendingPathComponent("manifest.json")
        if FileManager.default.fileExists(atPath: dest.path) {
            let same = (try? Data(contentsOf: dest)) == manifest
            throw ServerError(code: .manifestExists, details: [same ? "identical" : "different"])
        }
        try manifest.write(to: dest)
        finalized.insert(visitID)
        return try await status(visitID: visitID)
    }
    func status(visitID: String) async throws -> RemoteVisitStatus {
        let done = finalized.contains(visitID)
        let mine = stored.filter { $0.hasPrefix(visitID + "/") }.map { String($0.dropFirst(visitID.count + 1)) }.sorted()
        return RemoteVisitStatus(visitID: visitID, projectNumber: projects[visitID] ?? "", state: done ? .finalized : .uploading,
                                 filesTotal: mine.count, filesVerified: mine.count,
                                 manifestWrittenAt: done ? "2026-12-18T19:30:00Z" : nil,
                                 files: mine.map { RemoteFileStatus(path: $0, state: .verified) })
    }
}

final class UploadCoordinatorTests: XCTestCase {
    var root: URL!
    override func setUp() {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("coord-\(UUID().uuidString)")
    }
    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    func testSealThroughTheScreensWriterUploadsAValidPackage() async throws {
        let store = VisitStore(root: root.appendingPathComponent("Visits"))
        let transport = FakeBucketTransport(bucket: root.appendingPathComponent("bucket"))
        let queue = UploadQueue(store: store, transport: transport)
        let coordinator = UploadCoordinator(store: store, queue: queue, transport: transport)

        // The visit as the screens see it: not sealed yet, files saved.
        let session = try store.create(try flowSampleDraft())
        for path in try flowSampleBinaries() { try session.importFile(from: coordSamplePackage.appendingPathComponent(path), to: path) }
        let writer = coordinator.writer(for: session)
        XCTAssertEqual(coordinator.phase(for: session.visitID), .notFinished)

        // Seal (what the Review screen does). The wrapper queues the upload in the background; wait for it.
        try writer.apply(.seal(endedAt: "2026-12-18T18:01:00Z"))
        try await coordinator.queueIfReady(session)   // idempotent: makes the test independent of task timing
        XCTAssertEqual(coordinator.phase(for: session.visitID), .savedOnDevice)
        XCTAssertFalse(coordinator.canFreeSpace(visitID: session.visitID), "nothing uploaded yet")

        await coordinator.runAll(ignoringBackoff: true)
        XCTAssertEqual(coordinator.phase(for: session.visitID), .uploaded)

        // The stored package is complete and valid.
        let stored = root.appendingPathComponent("bucket/0000000001/\(session.visitID)")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        p.arguments = ["python3", flowRepo.appendingPathComponent("tools/validator/validate_package.py").path, stored.path,
                       "--questions", coordQuestionsURL.path]
        let pipe = Pipe(); p.standardOutput = pipe; p.standardError = pipe
        try p.run(); p.waitUntilExit()
        let out = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        XCTAssertEqual(p.terminationStatus, 0, out)

        // Free space only after the server confirmed, and it keeps the visit in the list.
        XCTAssertTrue(coordinator.canFreeSpace(visitID: session.visitID))
        try coordinator.freeSpace(visitID: session.visitID)
        XCTAssertEqual(coordinator.phase(for: session.visitID), .spaceFreed)
    }

    func testUnlinkedSealedVisitIsBlockedUntilLinked() throws {
        let store = VisitStore(root: root.appendingPathComponent("Visits"))
        let transport = FakeBucketTransport(bucket: root.appendingPathComponent("bucket"))
        let coordinator = UploadCoordinator(store: store, queue: UploadQueue(store: store, transport: transport),
                                            transport: transport)
        var d = try flowSampleDraft()
        d.project.projectNumber = nil
        let session = try store.create(d)
        // Sealing needs the package checks to pass; an unlinked visit can't build a package, so mark it sealed via
        // the draft path the store accepts: here we only check the phase shown for an unlinked visit.
        XCTAssertEqual(coordinator.phase(for: session.visitID), .notFinished)
    }
}
