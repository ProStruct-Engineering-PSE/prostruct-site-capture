import CaptureModels
import Foundation
import XCTest
@testable import CaptureCore

/// v2 merged onto main: the on-device check (PackageChecker) accepts the draft behind EVERY sample package: v1, the
/// correction, structure-only, check-existing-drawings (pins), v2 (mesh, video, scan frames) and the package with
/// both a visit mode with framing and v2 files. Made-up sample data only.
final class AllSamplesCheckerTests: XCTestCase {
    let samples = repoRoot.appendingPathComponent("samples/packages/0000000001")

    /// Rebuild the VisitDraft behind a sample package from its JSON files, including the optional round 3 and v2 files.
    func draft(_ dir: URL) throws -> VisitDraft {
        func load<T: Decodable>(_ t: T.Type, _ p: String) throws -> T {
            try JSONDecoder().decode(t, from: Data(contentsOf: dir.appendingPathComponent(p)))
        }
        func has(_ p: String) -> Bool { FileManager.default.fileExists(atPath: dir.appendingPathComponent(p).path) }
        func jsons(_ folder: String) throws -> [String] {
            guard has(folder) else { return [] }
            return try FileManager.default.contentsOfDirectory(atPath: dir.appendingPathComponent(folder).path)
                .filter { $0.hasSuffix(".json") }.sorted().map { "\(folder)/\($0)" }
        }
        let m = try load(Manifest.self, "manifest.json")
        let cl = try load(ChecklistFile.self, "checklist.json")
        let questions = try SiteQuestionsFormat.readQuestions(Data(contentsOf: sampleQuestions))
        let entries = cl.items.map {
            ChecklistEntry(id: $0.id, source: $0.source, section: $0.section, title: $0.title, how: $0.how,
                           required: $0.required, modeScope: $0.modeScope)
        }
        var d = VisitDraft(visitID: m.visitID,
                           project: ProjectRef(projectNumber: m.projectNumber, address: m.address, jobType: m.jobType),
                           engineer: EngineerRef(engineerID: m.visitedBy.engineerID, name: m.visitedBy.name),
                           replaces: m.replaces, startedAt: m.startedAt, device: m.device,
                           standinsActive: m.standinsActive, checklist: entries,
                           standardListVersion: cl.standardListVersion, fable: cl.fable, questions: questions)
        d.visitMode = m.visitMode
        d.arrivalGPS = m.gps
        d.arrivalGPSNullReason = m.nullReasons["gps"]
        d.floorplan = try load(FloorplanFile.self, "floorplan.json")
        d.structure = try load(StructureFile.self, "structure.json")
        d.site = try load(SiteFile.self, "site.json")
        d.measurements = try load(MeasurementsFile.self, "measurements.json")
        d.answers = try load(SiteAnswersFile.self, "site_answers.json").answers
        if has(PackageFormat.framingPlan) {
            let f = try load(FramingPlanFile.self, PackageFormat.framingPlan)
            d.framingRuns = f.runs
            d.sketchRooms = f.sketchRooms.isEmpty ? nil : f.sketchRooms
        }
        if has(PackageFormat.plangenFields) {
            d.plangen = VisitDraft.plangenFields(from: try load(PlangenFieldsFile.self, PackageFormat.plangenFields))
        }
        if has(PackageFormat.drawingPins) {
            let f = try load(DrawingPinsFile.self, PackageFormat.drawingPins)
            var p = DrawingPinsDraft()
            p.pins = f.pins; p.drawings = f.drawings; p.lastNumber = f.pins.map(\.number).max() ?? 0
            d.drawingPins = p
        }
        for item in cl.items {
            d.progress[item.id] = ItemProgress(status: item.status, reason: item.reason, captures: item.captures,
                                               closedByPins: item.closedByPins)
        }
        d.photos = try jsons("photos").map { try load(PhotoMeta.self, $0) }
        d.notes = try jsons("notes").map { try load(NoteMeta.self, $0) }
        d.scannedRooms = has("scans") ? try FileManager.default.contentsOfDirectory(atPath: dir.appendingPathComponent("scans").path)
            .filter { $0.hasSuffix(".usdz") }.map { String($0.dropLast(5)) }.sorted() : []
        // v2 additions (only in new files, D-30).
        if has(PackageFormat.scanFrames) { d.scanFrames = try load(ScanFramesFile.self, PackageFormat.scanFrames) }
        d.meshes = try jsons("meshes").map { try load(MeshMeta.self, $0) }
        d.videos = try jsons("video").map { try load(VideoMeta.self, $0) }
        if has(PackageFormat.captureV2) {
            let f = try load(CaptureV2File.self, PackageFormat.captureV2)
            d.v2Positions = f.photos.merging(f.notes) { a, _ in a }
        }
        return d
    }

    func testCheckerAcceptsEverySample() throws {
        let names = try FileManager.default.contentsOfDirectory(atPath: samples.path).filter { $0.hasPrefix("V") }.sorted()
        XCTAssertEqual(names, ["V20261218-K7Q2M9XA", "V20261218-M3SH8VD2", "V20261222-P3R8T2WC", "V20261229-S5N4H8ZD",
                               "V20270105-D7W3K9PB", "V20270112-C4M8V2QX", "V20270118-DK7P4R2M", "V20270119-H6G2P4ND",
                               "V20270119-RW3T8N6Q"])
        for name in names {
            let dir = samples.appendingPathComponent(name)
            let d = try draft(dir)
            let problems = PackageChecker.check(draft: d, fileExists: {
                FileManager.default.fileExists(atPath: dir.appendingPathComponent($0).path)
            })
            XCTAssertEqual(problems, [], name)
        }
    }

    /// D-JT-6: the deck and retaining wall samples carry `optional_for_job_type`, and the check really checks it:
    /// the same package under another job type is refused, item by item.
    func testJobTypeSamplesAndTheirMarker() throws {
        for (name, jobType, reason) in [("V20270118-DK7P4R2M", JobType.deckPatioPorch, "Not needed for a deck/patio/porch visit"),
                                         ("V20270119-RW3T8N6Q", JobType.retainingWall, "Not needed for a retaining wall visit")] {
            let dir = samples.appendingPathComponent(name)
            let d = try draft(dir)
            XCTAssertEqual(d.project.jobType, jobType)
            let scoped = d.checklist.filter { $0.modeScope == .optionalForJobType }
            XCTAssertTrue(scoped.contains { $0.id == "RM-1" } && scoped.contains { $0.id == "FR-1" }, name)
            XCTAssertTrue(scoped.allSatisfy { !$0.required }, name)
            XCTAssertEqual(d.progress["RM-1"]?.reason, reason)
            var other = d
            other.project.jobType = .remodel
            let problems = PackageChecker.check(draft: other, fileExists: {
                FileManager.default.fileExists(atPath: dir.appendingPathComponent($0).path)
            })
            XCTAssertTrue(problems.contains("checklist RM-1: mode_scope optional_for_job_type on an item this job type does not make optional"),
                          "\(problems)")
        }
    }

    /// The new sample really has both: a visit mode with framing, and v2 files.
    func testCombinedSampleHasRoundThreeAndV2() throws {
        let d = try draft(samples.appendingPathComponent("V20270112-C4M8V2QX"))
        XCTAssertEqual(d.mode, .structureOnly)
        XCTAssertFalse(d.runs.isEmpty)
        XCTAssertEqual(d.meshes.count, 2)
        XCTAssertEqual(d.videos.count, 1)
        XCTAssertEqual(d.scanFrames?.frames.count, 2)
        XCTAssertEqual(V2Package(d, projectNumber: "0000000001").captureFeatures, [.mesh, .video, .scanFrame])
        // And the check is really run on it: a missing mesh file and a framing run on an unknown member are refused.
        let dir = samples.appendingPathComponent("V20270112-C4M8V2QX")
        let noPly = PackageChecker.check(draft: d, fileExists: {
            !$0.hasSuffix(".ply") && FileManager.default.fileExists(atPath: dir.appendingPathComponent($0).path)
        })
        XCTAssertFalse(noPly.isEmpty)
        var broken = d
        if var runs = broken.framingRuns, let i = runs.firstIndex(where: { $0.values.memberID != nil }) {
            runs[i].values.memberID = "J-99"; broken.framingRuns = runs
        }
        XCTAssertFalse(PackageChecker.check(draft: broken, fileExists: {
            FileManager.default.fileExists(atPath: dir.appendingPathComponent($0).path)
        }).isEmpty)
    }
}
