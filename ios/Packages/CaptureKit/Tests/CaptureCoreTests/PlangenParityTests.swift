import CaptureModels
import Foundation
import XCTest
@testable import CaptureCore

// D-PG-9: the on-device check (PlangenRules inside PackageChecker) and the reference validator (tools/validator)
// agree on plangen_fields.json: both accept, or both refuse. Same harness as Review3ParityTests
// (tools/validator/parity_helper.py). Skipped without python3. Made-up sample data.
final class PlangenParityTests: XCTestCase {
    typealias Case = (name: String, edit: (inout VisitDraft) -> Void)

    /// Every fact filled in correctly (what the updated app writes).
    static func filled(_ d: inout VisitDraft) {
        var f = PlangenFields()
        for w in d.floorplan.walls {
            f.walls[w.id] = w.values.side == .exterior ? WallLineInfo(.face, faceSide: .right) : WallLineInfo(.centreline)
        }
        let tapes = d.measurements.measurements.filter { $0.values.kind == .tapeCheck }.map(\.id)
        for (i, id) in tapes.enumerated() { f.tapeChecks[id] = TapeCorners(from: "B-1.SW", to: i == 0 ? "B-1.SE" : "W-4.start") }
        for m in d.structure.members {
            switch m.values.type {
            case .joist: f.members[m.id] = MemberPlanInfo(use: .floor)
            case .rafter: f.members[m.id] = MemberPlanInfo(use: .roof)
            case .header: f.members[m.id] = MemberPlanInfo(use: .floor, ends: MemberEnds(start: "W-1", end: nil))
            default: break
            }
        }
        f.chimneys[d.structure.chimneys[0].id] = ChimneyPlanPoint(buildingID: "B-1", planPoint: PlanPoint(xFt: -1, yFt: 15))
        d.plangen = f
        d.structure.chimneys[0].values.serves = ChimneyServes.fireplaceInUse.rawValue
    }

    func edit(_ f: @escaping (inout PlangenFields) -> Void) -> (inout VisitDraft) -> Void {
        { d in Self.filled(&d); var p = d.plangen!; f(&p); d.plangen = p }
    }

    var cases: [Case] {
        [
            ("pg_00_every_field", { d in Self.filled(&d) }),
            ("pg_01_face_without_side", edit { $0.walls["W-1"] = WallLineInfo(.face) }),
            ("pg_02_corner_unknown_building", edit { $0.tapeChecks["M-1"]?.fromCorner = "B-9.SW" }),
            ("pg_03_corner_unknown_wall", edit { $0.tapeChecks["M-2"]?.toCorner = "W-99.end" }),
            ("pg_04_corner_bad_name", edit { $0.tapeChecks["M-2"]?.toCorner = "south-west" }),
            ("pg_05_ends_unknown_element", edit { $0.members["H-1"] = MemberPlanInfo(ends: MemberEnds(start: "J-1", end: nil)) }),
            ("pg_06_ends_on_a_post", edit { $0.members["H-1"] = MemberPlanInfo(ends: MemberEnds(start: "P-1", end: "W-1")) }),
            ("pg_07_chimney_unknown_building", edit { $0.chimneys["CH-1"]?.buildingID = "B-7" }),
            ("pg_08_use_on_a_post", edit { $0.members["P-1"] = MemberPlanInfo(use: .floor) }),
            // Left out of the file, so fine for both: facts of a deleted wall, ends on a joist, corners on a height.
            ("pg_09_left_out", edit {
                $0.walls["W-99"] = WallLineInfo(.centreline)
                $0.members["J-1"] = MemberPlanInfo(ends: MemberEnds(start: "W-1", end: "W-3"))
                $0.tapeChecks["M-3"] = TapeCorners(from: "W-1.start", to: nil)
            }),
        ]
    }

    func testCheckerAndValidatorAgreeOnPlangenFields() throws {
        let python = ["/usr/bin/python3", "/usr/local/bin/python3", "/opt/homebrew/bin/python3"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
        guard let python else { throw XCTSkip("python3 not found") }
        let base = try sampleDraft()
        let have = Set(try sampleBinaries())
        let root = tempDir()
        var swift: [String: Bool] = [:]
        for c in cases {
            var d = base
            c.edit(&d)
            let problems = PackageChecker.check(draft: d, fileExists: { have.contains($0) || $0.hasSuffix(".json") })
            swift[c.name] = problems.isEmpty
            let dir = root.appendingPathComponent(c.name)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try PackageJSON.encode(d.structure).write(to: dir.appendingPathComponent("structure.json"))
            if let f = d.plangenFieldsFile {
                try PackageJSON.encode(f).write(to: dir.appendingPathComponent(PackageFormat.plangenFields))
            }
        }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: python)
        proc.arguments = [repoRoot.appendingPathComponent("tools/validator/parity_helper.py").path, root.path]
        let out = Pipe()
        proc.standardOutput = out
        try proc.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        XCTAssertEqual(proc.terminationStatus, 0)
        var py: [String: Bool] = [:]
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
            let parts = line.split(separator: " ")
            if parts.count == 2 { py[String(parts[0])] = parts[1] == "ok" }
        }
        XCTAssertEqual(Set(py.keys), Set(swift.keys))
        for ok in ["pg_00_every_field", "pg_06_ends_on_a_post", "pg_08_use_on_a_post", "pg_09_left_out"] {
            XCTAssertEqual(swift[ok], true, ok)
            XCTAssertEqual(py[ok], true, ok)
        }
        for name in swift.keys.sorted() {
            XCTAssertEqual(swift[name], py[name], "\(name): app says \(swift[name]! ? "ok" : "refused"), "
                           + "validator says \(py[name].map { $0 ? "ok" : "refused" } ?? "nothing")")
        }
    }

    /// The v0.1 files never carry the facts; the new file does, and reads back into the draft unchanged.
    func testFactsGoOnlyIntoTheNewFile() throws {
        var d = try sampleDraft()
        XCTAssertNil(d.plangenFieldsFile, "nothing recorded: no file")
        Self.filled(&d)
        for text in [try PackageJSON.encode(d.floorplan), try PackageJSON.encode(d.measurements)].map({ String(decoding: $0, as: UTF8.self) }) {
            XCTAssertFalse(text.contains("wall_line") || text.contains("from_corner"))
        }
        let s = String(decoding: try PackageJSON.encode(d.structure), as: UTF8.self)
        XCTAssertFalse(s.contains("plan_point") || s.contains("\"ends\"") || s.contains("\"use\""))
        let file = try XCTUnwrap(d.plangenFieldsFile)
        XCTAssertEqual(file.walls.map(\.id), d.floorplan.walls.map(\.id), "in package order")
        let text = String(decoding: try PackageJSON.encode(file), as: UTF8.self)
        XCTAssertTrue(text.contains("\"end\" : null"), "a not-seen end is an explicit null")
        XCTAssertFalse(text.contains("face_side\" : null"), "no face side on a centreline")
        let back = try JSONDecoder().decode(PlangenFieldsFile.self, from: PackageJSON.encode(file))
        XCTAssertEqual(VisitDraft.plangenFields(from: back), d.plangen)
    }

    /// Changes: set, clear, and a deleted record takes its facts with it.
    func testChangesAndRemoval() throws {
        var d = try sampleDraft()
        try VisitChange.setWallLine(wallID: "W-1", WallLineInfo(.face, faceSide: .left)).apply(to: &d)
        try VisitChange.setMemberPlanInfo(memberID: "H-1", MemberPlanInfo(use: .roof)).apply(to: &d)
        try VisitChange.setTapeCorners(measurementID: "M-1", TapeCorners(from: "B-1.SW", to: nil)).apply(to: &d)
        try VisitChange.setChimneyPoint(chimneyID: "CH-1", ChimneyPlanPoint(buildingID: "B-1", planPoint: PlanPoint(xFt: 1, yFt: 2))).apply(to: &d)
        XCTAssertEqual(d.plangenFieldsFile?.walls.count, 1)
        try VisitChange.setMemberPlanInfo(memberID: "H-1", MemberPlanInfo()).apply(to: &d)
        XCTAssertNil(d.plangen?.members["H-1"], "an empty entry is cleared")
        try VisitChange.removeElement(id: "W-1").apply(to: &d)
        XCTAssertNil(d.plangen?.walls["W-1"])
        try VisitChange.setTapeCorners(measurementID: "M-1", nil).apply(to: &d)
        try VisitChange.setChimneyPoint(chimneyID: "CH-1", nil).apply(to: &d)
        XCTAssertNil(d.plangen, "nothing left: back to nil")
        // The draft keeps them across a save (journal) round trip.
        try VisitChange.setWallLine(wallID: "W-2", WallLineInfo(.centreline)).apply(to: &d)
        let again = try JSONDecoder().decode(VisitDraft.self, from: JSONEncoder().encode(d))
        XCTAssertEqual(again.plangen, d.plangen)
    }

    /// The sample made by the updated app reads back with nothing lost.
    func testNewSampleRoundTrips() throws {
        let dir = repoRoot.appendingPathComponent("samples/packages/0000000001/V20270119-H6G2P4ND")
        let raw = try Data(contentsOf: dir.appendingPathComponent(PackageFormat.plangenFields))
        let back = try PackageJSON.encode(try JSONDecoder().decode(PlangenFieldsFile.self, from: raw))
        XCTAssertEqual(try JSONDecoder().decode(JSONValue.self, from: back), try JSONDecoder().decode(JSONValue.self, from: raw))
    }
}
