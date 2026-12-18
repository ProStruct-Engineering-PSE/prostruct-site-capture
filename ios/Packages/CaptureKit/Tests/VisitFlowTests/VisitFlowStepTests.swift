import CaptureModels
import Foundation
import XCTest
@testable import VisitFlow

func photo(_ id: String, items: [String]) -> PhotoMeta {
    PhotoMeta(id: id, takenAt: "2026-12-18T17:01:00Z", takenBy: "ENG-0007", roomID: nil, checklistItemIDs: items,
              elementIDs: [], wallID: nil, gps: nil, pose: nil, widthPx: 4032, heightPx: 3024,
              nullReasons: ["gps": "No fix", "pose": "Not in a scan"])
}

/// A fresh visit (no records) from the demo checklist.
func emptyDraft(questions: SiteQuestionSet? = nil, jobType: JobType = .remodel) -> VisitDraft {
    let c = try! DemoChecklistProvider().checklist(for: jobType, questions: questions)
    return VisitDraft(visitID: "V20261218-K7Q2M9XA",
                      project: ProjectRef(projectNumber: "0000000001", address: "100 Example Street (made up)",
                                          jobType: jobType),
                      engineer: testEngineer, startedAt: "2026-12-18T17:00:00Z", device: testDevice,
                      standinsActive: [], checklist: c.items, standardListVersion: c.version,
                      fable: .init(status: .standin, schemaVersion: nil), questions: questions)
}

final class VisitStepTests: XCTestCase {
    func testEveryItemOfTheStandardListBelongsToAStep() {
        for i in DemoServerAPI.standardEntries(for: .remodel) {
            XCTAssertNotNil(VisitStep.step(for: i), i.id)
        }
        XCTAssertEqual(VisitStep.allCases.first, .arrive)
        XCTAssertEqual(VisitStep.allCases.last, .review)
    }

    func testArriveShowsGPSOnceWithItsChecklistItem() throws {
        let d = emptyDraft()
        XCTAssertTrue(d.checklist.contains { $0.id == Arrive.gpsItem })
        let todo = StepItems.todo(.arrive, in: d)
        let gps = todo.filter { $0.text.contains("GPS") }
        XCTAssertEqual(gps.count, 1, "\(todo.map(\.text))")
        XCTAssertEqual(todo.first?.text, "GPS, date and time")
        XCTAssertEqual(todo.first?.itemID, Arrive.gpsItem, "so it keeps \"Can't do this? Give a reason\"")
        XCTAssertEqual(VisitSteps.progress(of: .arrive, in: d).missing.filter { $0.contains("GPS") }.count, 1)
    }

    func testArriveStep() throws {
        let w = MemoryVisitWriter(emptyDraft())
        var p = VisitSteps.progress(of: .arrive, in: w.draft)
        XCTAssertEqual(p.state, .notStarted)
        XCTAssertEqual(p.missing.first, "GPS, date and time")
        XCTAssertThrowsError(try Arrive.record(w, fix: nil, reason: "", now: Date()))
        try Arrive.record(w, fix: GPSFix(lat: 37, lon: -122, accuracyM: 8), now: TestClock().now)
        XCTAssertEqual(w.draft.progress["ARR-3"]?.status, .done)
        p = VisitSteps.progress(of: .arrive, in: w.draft)
        XCTAssertEqual(p.state, .inProgress)
        XCTAssertEqual(p.missing, ["Street-front photo", "Address number photo"])
        try w.apply(.addPhoto(photo("IMG_001", items: [Arrive.streetFrontItem])))
        try w.apply(.addPhoto(photo("IMG_002", items: [Arrive.addressNumberItem])))
        try AutoProgress.apply(w)
        XCTAssertEqual(w.draft.progress["ARR-1"]?.captures, ["IMG_001"])
        XCTAssertEqual(VisitSteps.progress(of: .arrive, in: w.draft).state, .done)
        XCTAssertEqual(Arrive.accuracyHint(GPSFix(lat: 0, lon: 0, accuracyM: 80)),
                       "GPS is rough (about 80 m). Step outside and try again if you can.")
    }

    func testNoGPSIsAReasonNotAGuess() throws {
        let w = MemoryVisitWriter(emptyDraft())
        try Arrive.record(w, fix: nil, now: Date())
        XCTAssertNil(w.draft.arrivalGPS)
        XCTAssertEqual(w.draft.arrivalGPSNullReason, Arrive.noFixReason)
    }

    func testBuildingWallTypesRoomsMeasurementsSteps() throws {
        var d = emptyDraft()
        XCTAssertEqual(VisitSteps.progress(of: .wallTypes, in: d).missing.first,
                       "Wall types (scan a room first, then pick the wall you measured at)")
        let full = sampleDraft()
        d.floorplan = full.floorplan
        let w = MemoryVisitWriter(d)
        XCTAssertTrue(VisitSteps.progress(of: .building, in: w.draft).missing.contains("Main house: first floor details"))
        XCTAssertEqual(VisitSteps.progress(of: .rooms, in: w.draft).missing,
                       ["Scan at least one room",
                        "Scan every room in the work area, named from the pick list",
                        "Ceiling height per room (scan, or taped)",
                        "Doors and windows: width, height, sill height",
                        "Walls to be removed (scope or plan sheet named), framing above each"])
        // Walls are matched to a type on the Wall types step, after the types are measured.
        XCTAssertTrue(VisitSteps.progress(of: .wallTypes, in: w.draft).missing
            .contains("Give a wall type (or a reason) to 4 walls"))
        let saver = FormSaver(writer: w, engineerID: "ENG-0007")
        var floor = FloorForm(floor: .first, buildingID: "B-1")
        floor.ceilingHeightFt.value = 8.1; floor.floorDepthIn = .cantCheck("Slab on grade, no floor framing")
        floor.roofSlopeInPerFt.value = 4; floor.plateHeightFt.value = 8.08
        try saver.save(floor)
        try AutoProgress.apply(w)
        XCTAssertEqual(w.draft.progress["FL-1"]?.status, .done)
        XCTAssertEqual(w.draft.progress["BLD-1"]?.status, .done)
        XCTAssertEqual(w.draft.progress["BLD-2"]?.status, .done)
        XCTAssertEqual(VisitSteps.progress(of: .building, in: w.draft).state, .done)

        XCTAssertTrue(VisitSteps.progress(of: .measurements, in: w.draft).missing.contains("Main house: 0 of 2 measured"))
        for (i, wall) in w.draft.floorplan.walls.prefix(2).enumerated() {
            var m = MeasurementForm(kind: .tapeCheck, buildingID: "B-1")
            m.from = "corner \(i)"; m.to = "corner \(i + 1)"; m.usePlanLength(of: wall)
            m.lengthFt.value = wall.values.lengthFt
            try saver.saveMeasurement(m)
        }
        try AutoProgress.apply(w)
        XCTAssertEqual(VisitSteps.progress(of: .measurements, in: w.draft).state, .done)
        XCTAssertEqual(w.draft.progress["BLD-3"]?.status, .done)

        // Walls: assigned, or a reason the engineer gave; the merge's placeholder doesn't count.
        var walls = w.draft.floorplan.walls
        walls[0].evidence.nullReasons["wall_type_id"] = WallAssignment.pendingReason
        XCTAssertFalse(WallAssignment.isAssigned(walls[0]))
        walls[1].evidence.nullReasons["wall_type_id"] = "Plaster both sides, type unclear"
        XCTAssertTrue(WallAssignment.isAssigned(walls[1]), "an engineer's reason counts")
    }

    func testQuestionsAndReviewSteps() throws {
        let w = MemoryVisitWriter(emptyDraft(questions: sampleQuestions))
        let p = VisitSteps.progress(of: .questions, in: w.draft)
        XCTAssertEqual(p.missing.count, 5)
        XCTAssertEqual(VisitSteps.progress(of: .questions, in: emptyDraft()).state, .done, "no questions: nothing to do")
        let r = VisitSteps.progress(of: .review, in: w.draft, review: BasicReviewGate().evaluate(w.draft))
        XCTAssertEqual(r.state, .inProgress)
        XCTAssertFalse(r.missing.isEmpty)
    }
}
