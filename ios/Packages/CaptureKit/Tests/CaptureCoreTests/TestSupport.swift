import CaptureModels
import Foundation
import XCTest
@testable import CaptureCore

/// Repo root, from this file's path (ios/Packages/CaptureKit/Tests/CaptureCoreTests/...).
let repoRoot: URL = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
let samplePackage = repoRoot.appendingPathComponent("samples/packages/0000000001/V20261218-K7Q2M9XA")
let sampleQuestions = repoRoot.appendingPathComponent("samples/site_questions_SAMPLE_v2.json")

func tempDir(_ name: String = #function) -> URL {
    let u = FileManager.default.temporaryDirectory
        .appendingPathComponent("capturecore-tests-\(UUID().uuidString.prefix(8))-\(name.filter(\.isLetter))")
    try! FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
    return u
}

// MARK: faults

struct SimulatedCrash: Error {}

/// The real disk, with faults on demand. After a simulated crash every call fails, as a dead process does nothing.
final class FaultyFileSystem: FileSystem, @unchecked Sendable {
    enum Fault {
        /// Write only the first `n` bytes of the next matching write, then "crash".
        case crashAfterBytes(Int)
        /// Write everything, then fsync fails.
        case failFsync
        /// Write `n` bytes, then ENOSPC (no crash: the app keeps running).
        case diskFull(afterBytes: Int)
        /// Crash just before the next rename.
        case crashBeforeRename
    }
    private let real = RealFileSystem()
    private let lock = NSLock()
    private var fault: Fault?
    /// Only writes to paths containing this text trigger the fault (nil = any).
    private var matching: String?
    private(set) var crashed = false

    func inject(_ f: Fault, onPathContaining m: String? = nil) {
        lock.lock(); fault = f; matching = m; lock.unlock()
    }

    private func alive() throws { if crashed { throw SimulatedCrash() } }

    private func take(_ url: URL) -> Fault? {
        lock.lock(); defer { lock.unlock() }
        guard let f = fault, matching == nil || url.path.contains(matching!) else { return nil }
        if case .crashBeforeRename = f { return nil }
        fault = nil
        return f
    }

    private func faultyWrite(_ data: Data, to url: URL, append: Bool) throws {
        try alive()
        let write = { (d: Data) throws in append ? try self.real.appendAndSync(d, to: url) : try self.real.writeAndSync(d, to: url) }
        switch take(url) {
        case .crashAfterBytes(let n)?:
            try write(data.prefix(n)); crashed = true; throw SimulatedCrash()
        case .failFsync?:
            try write(data); throw FileSystemError(operation: "fsync", errorNumber: EIO, path: url.path)
        case .diskFull(let n)?:
            try write(data.prefix(n)); throw FileSystemError(operation: "write", errorNumber: ENOSPC, path: url.path)
        default:
            try write(data)
        }
    }

    func fileExists(_ url: URL) -> Bool { real.fileExists(url) }
    func isDirectory(_ url: URL) -> Bool { real.isDirectory(url) }
    func createDirectory(_ url: URL) throws { try alive(); try real.createDirectory(url) }
    func contentsOfDirectory(_ url: URL) throws -> [String] { try real.contentsOfDirectory(url) }
    func read(_ url: URL) throws -> Data { try real.read(url) }
    func size(_ url: URL) throws -> Int64 { try real.size(url) }
    func writeAndSync(_ data: Data, to url: URL) throws { try faultyWrite(data, to: url, append: false) }
    func appendAndSync(_ data: Data, to url: URL) throws { try faultyWrite(data, to: url, append: true) }
    func copyAndSync(from source: URL, to destination: URL) throws {
        try faultyWrite(try real.read(source), to: destination, append: false)
    }
    func rename(_ source: URL, to destination: URL) throws {
        try alive()
        lock.lock()
        if case .crashBeforeRename? = fault, matching == nil || destination.path.contains(matching!) {
            fault = nil; crashed = true; lock.unlock(); throw SimulatedCrash()
        }
        lock.unlock()
        try real.rename(source, to: destination)
    }
    func remove(_ url: URL) throws { try alive(); try real.remove(url) }
    func truncate(_ url: URL, to length: Int64) throws { try alive(); try real.truncate(url, to: length) }
    func readChunks(_ url: URL, chunkSize: Int, _ body: (Data) throws -> Void) throws {
        try real.readChunks(url, chunkSize: chunkSize, body)
    }
}

// MARK: clock and random

final class TestClock: ClockSource, @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date
    init(_ start: Date = Timestamps.date("2026-12-18T19:00:00Z")!) { current = start }
    func now() -> Date { lock.lock(); defer { lock.unlock() }; return current }
    func advance(_ s: TimeInterval) { lock.lock(); current = current.addingTimeInterval(s); lock.unlock() }
}

/// Always the middle of the jitter range, so delays are exactly 5 s, 15 s, 45 s ...
struct MidRandom: RandomSource { func nextUnit() -> Double { 0.5 } }

// MARK: contract types without public initializers: built from JSON

func decodeJSON<T: Decodable>(_ type: T.Type, _ object: Any) -> T {
    try! JSONDecoder().decode(type, from: JSONSerialization.data(withJSONObject: object))
}

func remoteStatus(_ visitID: String, state: String, files: [(String, String)] = [], manifestWritten: Bool = false) -> RemoteVisitStatus {
    decodeJSON(RemoteVisitStatus.self, [
        "visit_id": visitID, "project_number": "0000000001", "state": state, "files_total": files.count,
        "files_verified": files.filter { $0.1 == "verified" }.count,
        "manifest_written_at": manifestWritten ? "2026-12-18T19:30:00Z" as Any : NSNull(),
        "files": files.map { ["path": $0.0, "state": $0.1] },
    ] as [String: Any])
}

// MARK: the sample package as a draft

/// Rebuild the VisitDraft behind the sample package from its JSON files (decoded with CaptureModels types).
func sampleDraft(state sealed: Bool = false) throws -> VisitDraft {
    func load<T: Decodable>(_ t: T.Type, _ p: String) throws -> T {
        try JSONDecoder().decode(t, from: Data(contentsOf: samplePackage.appendingPathComponent(p)))
    }
    let m = try load(Manifest.self, "manifest.json")
    let cl = try load(ChecklistFile.self, "checklist.json")
    let answers = try load(SiteAnswersFile.self, "site_answers.json")
    let questions = try SiteQuestionsFormat.readQuestions(Data(contentsOf: sampleQuestions))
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
    if FileManager.default.fileExists(atPath: samplePackage.appendingPathComponent(PackageFormat.framingPlan).path) {
        let framing = try load(FramingPlanFile.self, PackageFormat.framingPlan)
        d.framingRuns = framing.runs
        d.sketchRooms = framing.sketchRooms.isEmpty ? nil : framing.sketchRooms
    }
    for item in cl.items { d.progress[item.id] = ItemProgress(status: item.status, reason: item.reason, captures: item.captures) }
    let fm = FileManager.default
    for name in try fm.contentsOfDirectory(atPath: samplePackage.appendingPathComponent("photos").path).sorted()
    where name.hasSuffix(".json") { d.photos.append(try load(PhotoMeta.self, "photos/\(name)")) }
    for name in try fm.contentsOfDirectory(atPath: samplePackage.appendingPathComponent("notes").path).sorted()
    where name.hasSuffix(".json") { d.notes.append(try load(NoteMeta.self, "notes/\(name)")) }
    d.scannedRooms = try fm.contentsOfDirectory(atPath: samplePackage.appendingPathComponent("scans").path)
        .filter { $0.hasSuffix(".usdz") }.map { String($0.dropLast(5)) }.sorted()
    if sealed { d.endedAt = m.endedAt; d.state = .sealed }
    return d
}

/// Binary files of the sample (photos, audio, scans, merged plans), as package-relative paths.
func sampleBinaries() throws -> [String] {
    let all = try RealFileSystem().allFiles(under: samplePackage)
    return all.filter { !$0.hasSuffix(".json") || $0.hasPrefix("scans/") }
}

/// The sample draft broken into the changes a real visit would journal, in capture order.
func sampleChanges(_ d: VisitDraft) -> [VisitChange] {
    var c: [VisitChange] = [.setArrival(gps: d.arrivalGPS, nullReason: d.arrivalGPSNullReason, at: d.startedAt)]
    c += d.photos.map(VisitChange.addPhoto)
    c += d.floorplan.buildings.map(VisitChange.upsertBuilding) + d.floorplan.floors.map(VisitChange.upsertFloor)
    c += d.floorplan.wallTypes.map(VisitChange.upsertWallType) + d.floorplan.walls.map(VisitChange.upsertWall)
    c += d.floorplan.openings.map(VisitChange.upsertOpening) + d.floorplan.rooms.map(VisitChange.upsertRoom)
    c += d.scannedRooms.map { VisitChange.addRoomScan(roomID: $0) }
    c += d.structure.members.map(VisitChange.upsertMember) + d.structure.foundations.map(VisitChange.upsertFoundation)
    c += d.structure.sheathing.map(VisitChange.upsertSheathing) + d.structure.hardware.map(VisitChange.upsertHardware)
    c += d.structure.chimneys.map(VisitChange.upsertChimney) + d.structure.roofing.map(VisitChange.upsertRoofing)
    c += d.site.groundSlopes.map(VisitChange.upsertGroundSlope) + d.site.propertyLines.map(VisitChange.upsertPropertyLine)
    c += d.site.nearbyStructures.map(VisitChange.upsertNearbyStructure) + d.site.utilities.map(VisitChange.upsertUtility)
    c.append(.setYard(d.site.yard))
    c += d.measurements.measurements.map(VisitChange.upsertMeasurement)
    c += d.notes.map(VisitChange.addNote)
    c += d.answers.map(VisitChange.answerQuestion)
    c += d.checklist.compactMap { e in d.progress[e.id].map { VisitChange.setItemProgress(itemID: e.id, progress: $0) } }
    return c
}

/// A fresh draft with the sample's header only (what a visit looks like when the engineer taps Start).
func emptySampleDraft() throws -> VisitDraft {
    let full = try sampleDraft()
    var d = VisitDraft(visitID: full.visitID, project: full.project, engineer: full.engineer, replaces: nil,
                       startedAt: full.startedAt, device: full.device, standinsActive: full.standinsActive,
                       checklist: full.checklist, standardListVersion: full.standardListVersion, fable: full.fable,
                       questions: full.questions)
    d.floorplan.projectNumber = full.project.projectNumber ?? ""
    return d
}

/// Run the real Python validator on a package folder. Returns (exit code, output).
/// `v01Reader`: run the pre-v2 validator (tools/validator/compat/pre-v2: main before v2, v1 + round 3) instead of the
/// current one.
func runValidator(_ dir: URL, questions: URL? = sampleQuestions, v01Reader: Bool = false) throws -> (Int32, String) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    let script = v01Reader ? "tools/validator/compat/pre-v2/validate_package.py" : "tools/validator/validate_package.py"
    var args = ["python3", repoRoot.appendingPathComponent(script).path, dir.path]
    if let q = questions { args += ["--questions", q.path] }
    p.arguments = args
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = pipe
    try p.run()
    let out = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    let text = String(decoding: out, as: UTF8.self)
    // Guard against a silent no-op: a run that checked the folder always ends with VALID/INVALID.
    XCTAssertTrue(text.contains("VALID"), text)
    return (p.terminationStatus, text)
}

/// capture_v2.json of an assembled package.
func captureV2(_ pkg: AssembledPackage) throws -> CaptureV2File {
    try JSONDecoder().decode(CaptureV2File.self, from: Data(contentsOf: pkg.fileURL(PackageFormat.captureV2)))
}

/// D-30: every v0.1 file of a v2 package is exactly v0.1 (no v2 keys), and the v0.1-era validator accepts the package.
func assertV01Files(_ pkg: AssembledPackage, file: StaticString = #filePath, line: UInt = #line) throws {
    for f in pkg.files where f.path.hasPrefix("photos/") || f.path.hasPrefix("notes/") {
        guard f.path.hasSuffix(".json") else { continue }
        let text = String(decoding: try Data(contentsOf: pkg.fileURL(f.path)), as: UTF8.self)
        XCTAssertFalse(text.contains("scan_pose") || text.contains("\"position"), f.path, file: file, line: line)
    }
    let manifest = String(decoding: try Data(contentsOf: pkg.manifestURL), as: UTF8.self)
    XCTAssertFalse(manifest.contains("capture_features"), file: file, line: line)
    let (code, out) = try runValidator(pkg.directory, v01Reader: true)
    XCTAssertEqual(code, 0, "v0.1-era validator: " + out, file: file, line: line)
}

/// Log entries on disk, for assertions.
func events(_ log: AppLog) -> [LogEvent] { log.pendingEntries().map(\.event) }
