import CaptureModels
import XCTest
@testable import FloorPlan

final class ScaleCheckTests: XCTestCase {
    func testDifferenceAndLimit() {
        // The sample package's M-1: taped 40 ft, plan 39.96 ft -> 0.48 in, limit 9.6 in (2% of 40 ft).
        let r = ScaleCheck.evaluate(tapedFt: 40, from: .init(xFt: 0, yFt: 0), to: .init(xFt: 39.96, yFt: 0))
        XCTAssertEqual(r.planLengthFt, 39.96)
        XCTAssertEqual(r.differenceIn, 0.48)
        XCTAssertEqual(r.limitIn, 9.6)
        XCTAssertFalse(r.isWarning)

        // Short length: the 1-inch floor applies.
        let short = ScaleCheck.evaluate(tapedFt: 3, from: .init(xFt: 0, yFt: 0), to: .init(xFt: 2.85, yFt: 0))
        XCTAssertEqual(short.limitIn, 1)
        XCTAssertEqual(short.differenceIn, 1.8)
        XCTAssertTrue(short.isWarning)
        XCTAssertTrue(short.message.contains("shorter"))

        // Exactly at the 1-inch limit is not a warning; over it is.
        XCTAssertFalse(ScaleCheckResult(tapedFt: 3, planLengthFt: 2.92, differenceIn: 1, limitIn: 1).isWarning)
        XCTAssertTrue(ScaleCheckResult(tapedFt: 3, planLengthFt: 2.91, differenceIn: -1.08, limitIn: 1).isWarning)
        let longer = ScaleCheck.evaluate(tapedFt: 50, from: .init(xFt: 0, yFt: 0), to: .init(xFt: 51.1, yFt: 0))
        XCTAssertEqual(longer.differenceIn, -13.2)
        XCTAssertEqual(longer.limitIn, 12)
        XCTAssertTrue(longer.isWarning)
        XCTAssertTrue(longer.message.contains("longer"))
        XCTAssertEqual(ScaleCheck.limitIn(forFeet: 50), 12)
        XCTAssertEqual(ScaleCheck.limitIn(forFeet: 4.1), 1)
    }

    func testRecordAndWarningLog() throws {
        var d = makeDraft()
        let rm = room("R-1", prefix: "a", corners: [p(0, 0), p(40, 0), p(40, 30), p(0, 30)])
        try apply(try FloorPlanMerger().merge(input([rm], origin: .wallEnd(wallIdentifier: "a-w1", end: .start))), to: &d)
        let sink = MemoryEventSink()

        let (ok, okResult) = try ScaleCheck.record(tapedText: "40' 0 1/2\"", from: .init(wallID: "W-1", end: .start),
                                                   to: .init(wallID: "W-1", end: .end), fromText: "SW inside corner",
                                                   toText: "SE inside corner", wallID: "W-1", buildingID: "B-1",
                                                   engineerID: engineer, recordedAt: at, in: d, sink: sink)
        XCTAssertEqual(ok.id, "M-1")
        XCTAssertEqual(ok.values.kind, .tapeCheck)
        XCTAssertEqual(ok.values.lengthFt, 40.04)
        XCTAssertEqual(ok.values.planLengthFt, 40)
        XCTAssertEqual(ok.values.differenceIn, 0.48)
        XCTAssertEqual(ok.values.usedFor, ["B-1"])
        XCTAssertEqual(ok.evidence.method, .measured)
        XCTAssertEqual(ok.evidence.methodByField, ["plan_length_ft": .scan])
        XCTAssertEqual(ok.evidenceProblems(), [])
        XCTAssertFalse(okResult.isWarning)
        XCTAssertTrue(sink.events.isEmpty)
        try VisitChange.upsertMeasurement(ok).apply(to: &d)

        // Across the house diagonally (50 ft on plan), taped 48 ft: 24 in off, limit 11.52 in.
        let (bad, badResult) = try ScaleCheck.record(tapedText: "48'", from: .init(wallID: "W-1", end: .start),
                                                     to: .init(wallID: "W-2", end: .end), fromText: "SW", toText: "NE",
                                                     wallID: nil, buildingID: "B-1", engineerID: engineer,
                                                     recordedAt: at, in: d, sink: sink)
        XCTAssertEqual(bad.id, "M-2")
        XCTAssertEqual(badResult.planLengthFt, 50)
        XCTAssertEqual(badResult.differenceIn, -24)
        XCTAssertTrue(badResult.isWarning)
        XCTAssertEqual(sink.events.map(\.event), [.captureScaleWarning])
        XCTAssertEqual(sink.events[0].fields["measurement_id"], "M-2")
        XCTAssertTrue(Set(sink.events[0].fields.keys).isDisjoint(with: LogPolicy.neverLogFields))

        XCTAssertThrowsError(try ScaleCheck.record(tapedText: "40", from: .init(wallID: "W-9", end: .start),
                                                   to: .init(wallID: "W-1", end: .end), fromText: "", toText: "",
                                                   wallID: nil, buildingID: "B-1", engineerID: engineer,
                                                   recordedAt: at, in: d)) {
            XCTAssertEqual($0 as? ScaleCheckError, .unknownWall("W-9"))
        }
        XCTAssertThrowsError(try ScaleCheck.record(tapedText: "-40", from: .init(wallID: "W-1", end: .start),
                                                   to: .init(wallID: "W-1", end: .end), fromText: "", toText: "",
                                                   wallID: nil, buildingID: "B-1", engineerID: engineer,
                                                   recordedAt: at, in: d)) {
            XCTAssertEqual($0 as? ScaleCheckError, .entry(.negative))
        }
        XCTAssertThrowsError(try ScaleCheck.record(tapedText: "40", from: .init(wallID: "W-1", end: .end),
                                                   to: .init(wallID: "W-2", end: .start), fromText: "", toText: "",
                                                   wallID: nil, buildingID: "B-1", engineerID: engineer,
                                                   recordedAt: at, in: d)) {
            XCTAssertEqual($0 as? ScaleCheckError, .samePoint)
        }

        // After a re-merge moves the walls, saved checks are recomputed.
        var walls = d.floorplan.walls
        walls[0].values.end.xFt = 39.9
        let refreshed = ScaleCheck.refresh(d.measurements.measurements,
                                           points: ["M-1": (WallPoint(wallID: "W-1", end: .start),
                                                            WallPoint(wallID: "W-1", end: .end))],
                                           walls: walls, sink: sink)
        XCTAssertEqual(refreshed.count, 1)
        XCTAssertEqual(refreshed[0].values.planLengthFt, 39.9)
        XCTAssertEqual(refreshed[0].values.differenceIn, 1.68)
        XCTAssertEqual(refreshed[0].evidenceProblems(), [])
    }
}
