import CaptureModels
import Foundation
import XCTest
@testable import CaptureCore

// Round 3 review: the on-device check (PackageChecker) and the reference validator (tools/validator) must agree on
// framing runs and drawing pins: both accept, or both refuse. Each case changes the sample draft, writes the optional
// file(s) the app would write, and asks tools/validator/parity_helper.py for the validator's answer.
// Skipped when python3 is not on the machine (the macOS app build does not run Swift tests). Made-up sample data.
final class Review3ParityTests: XCTestCase {
    typealias Case = (name: String, edit: (inout VisitDraft) -> Void)

    func pin(_ n: Int, item: String? = "FL-1", status: PinStatus? = .confirmed, x: Double = 0.4, page: Int = 1,
             reason: String? = nil, file: String = "FILE-SAMPLE-1", elements: [String] = [],
             photos: [String]? = nil, photoNull: String? = nil, values: [String: JSONValue]? = nil) -> DrawingPin {
        DrawingPin(id: DrawingPin.id(number: n), number: n, drawingFileID: file, page: page, xFrac: x, yFrac: 0.5,
                   itemID: item, status: status, values: values, reason: reason, photos: photos ?? [],
                   photoNullReason: photoNull ?? ((photos ?? []).isEmpty ? "Photo not needed for this check" : nil),
                   elementIDs: elements, recordedBy: "ENG-0007", recordedAt: "2026-12-18T18:00:00Z")
    }

    func withPins(_ d: inout VisitDraft, _ pins: [DrawingPin]) {
        var draft = DrawingPinsDraft()
        draft.drawings = [PinnedDrawing(fileID: "FILE-SAMPLE-1", kind: .pdf, pages: 3, bytes: 1000,
                                        updatedAt: "2026-12-10T09:00:00Z")]
        draft.pins = pins
        draft.lastNumber = pins.map(\.number).max() ?? 0
        d.drawingPins = draft
    }

    func editRun(_ id: String, _ f: @escaping (inout Record<FramingRunValues>) -> Void) -> (inout VisitDraft) -> Void {
        { d in
            guard var runs = d.framingRuns, let i = runs.firstIndex(where: { $0.id == id }) else { return }
            f(&runs[i]); d.framingRuns = runs
        }
    }

    var cases: [Case] {
        [
            ("framing_00_sample", { _ in }),
            ("framing_01_duplicate_id", editRun("FP-2") { $0.id = "FP-1" }),
            ("framing_02_unknown_member", editRun("FP-1") { $0.values.memberID = "J-99" }),
            ("framing_03_unknown_building", editRun("FP-1") { $0.values.buildingID = "B-9" }),
            ("framing_04_sketch_on_scanned_floor", editRun("FP-1") { $0.values.frame = .sketch }),
            ("framing_05_no_points_no_reason", editRun("FP-1") { $0.values.points = nil; $0.evidence.nullReasons = [:] }),
            ("framing_06_area_with_two_points", editRun("FP-1") {
                $0.values.points = [PlanPoint(xFt: 0, yFt: 0), PlanPoint(xFt: 3, yFt: 0)] }),
            ("framing_07_unknown_room", editRun("FP-1") { $0.values.roomID = "R-99" }),
            ("framing_08_bearing_wall_not_bearing", { d in
                if let i = d.floorplan.walls.firstIndex(where: { $0.id == "W-5" }) { d.floorplan.walls[i].values.bearing = false }
            }),
            ("framing_09_wrong_shape", editRun("FP-1") { $0.values.shape = .line }),
            ("framing_10_bad_id", editRun("FP-1") { $0.id = "RUN-1" }),
            ("framing_11_points_and_a_reason", editRun("FP-1") { $0.evidence.nullReasons = ["points": "Hidden by finishes"] }),
            ("pins_00_one_good_pin", { d in self.withPins(&d, [self.pin(1)]) }),
            ("pins_01_unknown_item", { d in self.withPins(&d, [self.pin(1, item: "ZZ-9")]) }),
            ("pins_02_off_the_page", { d in self.withPins(&d, [self.pin(1, x: 1.4)]) }),
            ("pins_03_cant_verify_without_reason", { d in self.withPins(&d, [self.pin(1, status: .cantVerify)]) }),
            ("pins_04_unknown_drawing", { d in self.withPins(&d, [self.pin(1, file: "FILE-NOPE")]) }),
            ("pins_05_unknown_element", { d in self.withPins(&d, [self.pin(1, elements: ["W-99"])]) }),
            ("pins_06_duplicate_number", { d in self.withPins(&d, [self.pin(1), self.pin(1, x: 0.6)]) }),
            ("pins_07_page_beyond_drawing", { d in self.withPins(&d, [self.pin(1, page: 9)]) }),
            ("pins_08_different_without_values", { d in self.withPins(&d, [self.pin(1, status: .different)]) }),
            ("pins_09_note_only_pin", { d in self.withPins(&d, [self.pin(1, item: nil, status: nil)]) }),
            ("pins_10_unknown_photo", { d in self.withPins(&d, [self.pin(1, photos: ["IMG_999"])]) }),
            // D-R3-2: only items a drawing can show.
            ("pins_11_location_and_time", { d in self.withPins(&d, [self.pin(1, item: "ARR-3")]) }),
            ("pins_12_photo_item", { d in self.withPins(&d, [self.pin(1, item: "UT-2")]) }),
            ("pins_13_room_scan", { d in self.withPins(&d, [self.pin(1, item: "RM-1")]) }),
            ("pins_14_measurement_item", { d in self.withPins(&d, [self.pin(1, item: "ST-2")]) }),
            // v2 merged onto main: scan frames (scan_frames.json + capture_v2.json) in a package that also has framing
            // on the plan and drawing pins. Both checks must agree here too (docs/V2_MERGE.md).
            ("v2_00_frames_with_framing_and_pins", { d in self.withPins(&d, [self.pin(1)]); self.withFrames(&d) }),
            ("v2_01_frame_unknown_building", { d in self.withFrames(&d) { $0.toBuilding?.buildingID = "B-9" } }),
            ("v2_02_frame_unknown_room", { d in self.withFrames(&d) { $0.roomIDs = ["R-99"] } }),
            ("v2_03_two_point_without_residual", { d in self.withFrames(&d) { $0.toBuilding?.method = .twoPoint } }),
            ("v2_04_untied_without_reason", { d in self.withFrames(&d) { $0.toBuilding = nil } }),
            ("v2_05_tilted_tie", { d in self.withFrames(&d) {
                $0.toBuilding?.transformM = [1, 0, 0, 0, 0, 0.8, 0.6, 0, 0, -0.6, 0.8, 0, 0, 0, 0, 1] } }),
            ("v2_06_frames_with_a_bad_framing_run", { d in self.withFrames(&d); self.editRun("FP-1") { $0.values.memberID = "J-99" }(&d) }),
        ]
    }

    /// One AR session frame, tied to the building as its reference frame (made up). `edit` breaks it for a case.
    func withFrames(_ d: inout VisitDraft, _ edit: (inout ScanFrameRecord) -> Void = { _ in }) {
        let tie = FrameTie(buildingID: "B-1", method: .referenceFrame,
                           transformM: [1, 0, 0, 0, 0, 0, 1, 0, 0, -1, 0, 0, 0, 0, 0, 1], verticalTied: true,
                           residualIn: nil, referencePointCount: nil, viaFrameID: nil)
        var fr = ScanFrameRecord(id: "SF-1", label: "Exterior walk", kind: .arSession,
                                 startedAt: "2026-12-18T17:50:00Z", toBuilding: tie)
        edit(&fr)
        d.scanFrames = ScanFramesFile(projectNumber: d.project.projectNumber ?? "", visitID: d.visitID, frames: [fr])
    }

    func testCheckerAndValidatorAgreeOnFramingAndPins() throws {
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
            try PackageJSON.encode(d.floorplan).write(to: dir.appendingPathComponent("floorplan.json"))
            if let f = d.framingPlanFile {
                try PackageJSON.encode(f).write(to: dir.appendingPathComponent(PackageFormat.framingPlan))
            }
            if let p = d.drawingPinsFile {
                try PackageJSON.encode(p).write(to: dir.appendingPathComponent(PackageFormat.drawingPins))
            }
            let v2 = V2Package(d, projectNumber: d.project.projectNumber ?? "")
            if let f = v2.scanFrames { try PackageJSON.encode(f).write(to: dir.appendingPathComponent(PackageFormat.scanFrames)) }
            if let f = v2.captureV2 { try PackageJSON.encode(f).write(to: dir.appendingPathComponent(PackageFormat.captureV2)) }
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
        var python_: [String: Bool] = [:]
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
            let parts = line.split(separator: " ")
            if parts.count == 2 { python_[String(parts[0])] = parts[1] == "ok" }
        }
        XCTAssertEqual(Set(python_.keys), Set(swift.keys))
        XCTAssertEqual(swift["framing_00_sample"], true, "the unchanged sample must pass the on-device check")
        XCTAssertEqual(python_["framing_00_sample"], true, "the unchanged sample must pass the validator")
        XCTAssertEqual(swift["pins_00_one_good_pin"], true)
        XCTAssertEqual(python_["pins_00_one_good_pin"], true)
        XCTAssertEqual(swift["v2_00_frames_with_framing_and_pins"], true, "round 3 and v2 files together are accepted")
        XCTAssertEqual(python_["v2_00_frames_with_framing_and_pins"], true)
        for name in swift.keys where name.hasPrefix("v2_") && name != "v2_00_frames_with_framing_and_pins" {
            XCTAssertEqual(python_[name], false, "\(name) is a broken package: the validator must refuse it")
        }
        for name in swift.keys.sorted() {
            XCTAssertEqual(swift[name], python_[name], "\(name): app says \(swift[name]! ? "ok" : "refused"), "
                           + "validator says \(python_[name].map { $0 ? "ok" : "refused" } ?? "nothing")")
        }
    }
}
