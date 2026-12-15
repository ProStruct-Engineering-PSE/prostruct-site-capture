import CaptureModels
import XCTest
@testable import FloorPlan

final class MeasurementEntryTests: XCTestCase {
    func feet(_ s: String) -> Double? { try? MeasurementEntry.feet(s).get() }
    func feetProblem(_ s: String) -> EntryProblem? {
        if case .failure(let p) = MeasurementEntry.feet(s) { return p }
        return nil
    }

    func testFeetFormats() {
        XCTAssertEqual(feet("12' 1 1/4\""), 12.1)
        XCTAssertEqual(feet("12'-6\""), 12.5)
        XCTAssertEqual(feet("12' 6"), 12.5)
        XCTAssertEqual(feet("12 6"), 12.5)
        XCTAssertEqual(feet("12.5"), 12.5)
        XCTAssertEqual(feet("150\""), 12.5)
        XCTAssertEqual(feet("12'"), 12)
        XCTAssertEqual(feet("  40’ 0 1/2”  "), 40.04)
        XCTAssertEqual(feet("0' 6\""), 0.5)
        XCTAssertEqual(feet("500"), 500)
    }

    func testFeetNonsenseIsRejected() {
        XCTAssertEqual(feetProblem(""), .empty)
        XCTAssertEqual(feetProblem("   "), .empty)
        XCTAssertEqual(feetProblem("-3"), .negative)
        XCTAssertEqual(feetProblem("−3' 2\""), .negative)
        XCTAssertEqual(feetProblem("0"), .zero)
        XCTAssertEqual(feetProblem("0' 0\""), .zero)
        XCTAssertEqual(feetProblem("500.5"), .tooLong(maxFt: 500))
        XCTAssertEqual(feetProblem("1e9"), .tooLong(maxFt: 500))
        XCTAssertEqual(feetProblem("12' 13\""), .inchPartTooLarge)
        XCTAssertEqual(feetProblem("12'-12\""), .inchPartTooLarge)
        XCTAssertEqual(feetProblem("12 14 1/2"), .inchPartTooLarge)
        XCTAssertEqual(feetProblem("nan"), .notFinite)
        XCTAssertEqual(feetProblem("inf"), .notFinite)
        XCTAssertEqual(feetProblem("twelve"), .unreadable)
        XCTAssertEqual(feetProblem("12' 6 1/0\""), .unreadable)
        XCTAssertFalse(EntryProblem.inchPartTooLarge.message.isEmpty)
    }

    func testInches() {
        XCTAssertEqual(try MeasurementEntry.inches("7 1/4").get(), 7.25)
        XCTAssertEqual(try MeasurementEntry.inches("7 1/4\"").get(), 7.25)
        XCTAssertEqual(try MeasurementEntry.inches("1/2").get(), 0.5)
        XCTAssertEqual(try MeasurementEntry.inches("16").get(), 16)
        XCTAssertEqual(try MeasurementEntry.inches("0", allowZero: true).get(), 0)
        XCTAssertThrowsError(try MeasurementEntry.inches("0").get()) { XCTAssertEqual($0 as? EntryProblem, .zero) }
        XCTAssertThrowsError(try MeasurementEntry.inches("-1").get()) { XCTAssertEqual($0 as? EntryProblem, .negative) }
        XCTAssertThrowsError(try MeasurementEntry.inches("300").get()) {
            XCTAssertEqual($0 as? EntryProblem, .tooLarge(maxIn: 240))
        }
        XCTAssertThrowsError(try MeasurementEntry.inches("2' 4").get()) { XCTAssertEqual($0 as? EntryProblem, .unreadable) }
        XCTAssertThrowsError(try MeasurementEntry.inches("").get()) { XCTAssertEqual($0 as? EntryProblem, .empty) }
    }

    func testMeasurementRecordTiedToWall() throws {
        var d = makeDraft()
        let rm = room("R-1", prefix: "a", corners: [p(0, 0), p(40, 0), p(40, 30), p(0, 30)])
        try apply(try FloorPlanMerger().merge(input([rm], origin: .wallEnd(wallIdentifier: "a-w1", end: .start))), to: &d)
        let m = try MeasurementEntry.measurement(text: "12' 1 1/4\"", kind: .span, from: "East wall", to: "Beam",
                                                 wallID: "W-2", buildingID: "B-1", usedFor: ["BM-1"],
                                                 engineerID: engineer, recordedAt: at, photos: ["IMG_014"], in: d)
        XCTAssertEqual(m.id, "M-1")
        XCTAssertEqual(m.values.lengthFt, 12.1)
        XCTAssertEqual(m.values.wallID, "W-2")
        XCTAssertNil(m.values.planLengthFt)
        XCTAssertEqual(m.evidence.nullReasons, ["plan_length_ft": "Not a tape check"])
        XCTAssertEqual(m.evidence.method, .measured)
        XCTAssertEqual(m.evidenceProblems(), [])
        try VisitChange.upsertMeasurement(m).apply(to: &d)
        let next = try MeasurementEntry.measurement(text: "8'", kind: .height, from: "Floor", to: "Ceiling", wallID: nil,
                                                    buildingID: "B-1", usedFor: ["R-1"], engineerID: engineer,
                                                    recordedAt: at, in: d)
        XCTAssertEqual(next.id, "M-2")
        XCTAssertThrowsError(try MeasurementEntry.measurement(text: "8'", kind: .span, from: "", to: "", wallID: "W-77",
                                                              buildingID: nil, usedFor: [], engineerID: engineer,
                                                              recordedAt: at, in: d)) {
            XCTAssertEqual($0 as? EntryProblem, .unknownWall("W-77"))
        }
        XCTAssertThrowsError(try MeasurementEntry.measurement(text: "13' 14", kind: .span, from: "", to: "", wallID: nil,
                                                              buildingID: nil, usedFor: [], engineerID: engineer,
                                                              recordedAt: at, in: d)) {
            XCTAssertEqual($0 as? EntryProblem, .inchPartTooLarge)
        }
    }

    func testRecordsEncodeLikeThePackage() throws {
        let d = makeDraft()
        let m = try MeasurementEntry.measurement(text: "8", kind: .other, from: "a", to: "b", wallID: nil,
                                                 buildingID: nil, usedFor: [], engineerID: engineer, recordedAt: at,
                                                 in: d)
        let json = String(decoding: try PackageJSON.encode(m), as: UTF8.self)
        XCTAssertTrue(json.contains("\"length_ft\" : 8"))
        XCTAssertTrue(json.contains("\"plan_length_ft\" : null"))
        XCTAssertTrue(json.contains("\"difference_in\" : null"))
    }
}
