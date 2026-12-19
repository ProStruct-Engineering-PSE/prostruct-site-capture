import CaptureCore
import CaptureModels
import Checklist
import Foundation
import XCTest
@testable import VisitFlow

// Round 3 review, Part B (visit modes): what the first tests did not look at.

final class Review3VisitModeTests: XCTestCase {
    private let notNeeded = "Not needed for a structure-only visit"

    /// A structure-only visit whose floor card was saved: plate height and roof slope measured, the level details
    /// written as "not needed for a structure-only visit".
    private func structureOnlyVisitWithAFloor() throws -> MemoryVisitWriter {
        let w = MemoryVisitWriter(try modeDraft(.structureOnly))
        var f = FloorForm(floor: .first, buildingID: "B-1").askingForJob(w.draft)
        f.plateHeightFt.value = 8.08; f.roofSlopeInPerFt.value = 4
        try FormSaver(writer: w, engineerID: "ENG-0007").save(f)
        XCTAssertEqual(w.draft.floorplan.floors[0].evidence.nullReasons["ceiling_height_ft"], notNeeded)
        return w
    }

    /// Changing the visit to "Everything" must not leave "Not needed for a structure-only visit" on a floor of what is
    /// now a full visit. The values are asked for again (the review blocks) instead of being excused by a mode that
    /// is no longer the visit's.
    func testReview3_ChangingToFullLeavesNoStructureOnlyReasonOnAFloor() throws {
        let w = try structureOnlyVisitWithAFloor()
        try VisitModes.change(w, to: .full)
        let floor = try XCTUnwrap(w.draft.floorplan.floors.first)
        XCTAssertFalse(floor.evidence.nullReasons.values.contains(notNeeded), "\(floor.evidence.nullReasons)")
        XCTAssertEqual(floor.values.plateHeightFt, 8.08, "what was measured stays")
        XCTAssertEqual(floor.values.roofSlopeInPerFt, 4)
        let blocking = ReviewGate.evaluate(w.draft).blocking.filter { $0.elementID == "first" }.map(\.message)
        XCTAssertTrue(blocking.contains("first: 'ceiling_height_ft' is null without a reason"), "\(blocking)")
        let text = String(decoding: try PackageJSON.encode(PackageAssembler.checklistFile(w.draft)), as: UTF8.self)
            + String(decoding: try PackageJSON.encode(w.draft.floorplan), as: UTF8.self)
        XCTAssertFalse(text.contains("structure-only"), "a full visit's package never names another mode")
    }

    /// And back again: the level details are "not needed" once more, so the floor does not block a structure-only
    /// visit. A reason the engineer typed is never replaced.
    func testReview3_ChangingBackToStructureOnlyDoesNotBlockOnTheFloor() throws {
        let w = try structureOnlyVisitWithAFloor()
        try VisitModes.change(w, to: .full)
        var f = FloorForm(editing: w.draft.floorplan.floors[0]).askingForJob(w.draft)
        f.levelFt.value = 0; f.ceilingHeightFt.value = 8; f.floorDepthIn = .cantCheck("Slab on grade")
        try FormSaver(writer: w, engineerID: "ENG-0007").save(f)
        try VisitModes.change(w, to: .structureOnly)
        XCTAssertEqual(w.draft.floorplan.floors[0].evidence.nullReasons, ["floor_depth_in": "Slab on grade"])

        let again = try structureOnlyVisitWithAFloor()
        try VisitModes.change(again, to: .verifyDrawings)
        try VisitModes.change(again, to: .structureOnly)
        let floor = again.draft.floorplan.floors[0]
        XCTAssertEqual(floor.evidenceProblems(), [])
        XCTAssertEqual(floor.evidence.nullReasons["ceiling_height_ft"], notNeeded)
        XCTAssertEqual(ReviewGate.evaluate(again.draft).blocking.filter { $0.elementID == "first" }.map(\.message), [])
    }

    /// The same through a correction: the floor that finishing wrote as "not needed" is carried over, and loses that
    /// reason when the correction becomes a full visit.
    func testReview3_CorrectionChangedToFullDropsTheCarriedNotNeededFloorReasons() throws {
        var d = try modeDraft(.structureOnly)
        for c in VisitModes.placeholderFloors(d, now: TestClock().now) { try c.apply(to: &d) }
        XCTAssertEqual(d.floorplan.floors.count, 1)
        d.floorplan.floors[0].evidence.carriedFromVisit = "V20261218-K7Q2M9XA"
        d.visitID = "V20261222-P3R8T2WC"; d.replaces = "V20261218-K7Q2M9XA"
        let w = MemoryVisitWriter(d)
        try VisitModes.change(w, to: .full)
        XCTAssertEqual(w.draft.floorplan.floors[0].evidence.nullReasons, [:])
        XCTAssertFalse(ReviewGate.evaluate(w.draft).canSeal)
    }

    /// The on-device check agrees with the validator: `mode_scope` only on an item the mode really makes optional.
    func testReview3_PackageCheckerRefusesAScopeTheModeDoesNotGive() throws {
        func problems(_ d: VisitDraft) -> [String] { PackageChecker.check(draft: d, fileExists: { _ in true }) }
        var d = try modeDraft(.structureOnly)
        XCTAssertFalse(problems(d).contains { $0.contains("does not make optional") })
        let i = try XCTUnwrap(d.checklist.firstIndex { $0.id == "FN-1" })
        d.checklist[i].required = false; d.checklist[i].modeScope = .optionalForMode
        XCTAssertTrue(problems(d).contains("checklist FN-1: mode_scope on an item this visit mode does not make optional"))
        // Scopes that fit structure only do not fit check-existing-drawings.
        var v = try modeDraft(.structureOnly)
        v.visitMode = .verifyDrawings
        let wrong = problems(v).filter { $0.contains("does not make optional") }
        XCTAssertTrue(wrong.contains { $0.contains("ST-1") } && wrong.contains { $0.contains("UT-1") }, "\(wrong)")
        XCTAssertFalse(wrong.contains { $0.contains("RM-1") || $0.contains("BLD-3") })
    }
}
