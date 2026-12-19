import CaptureCore
import CaptureModels
import Foundation
import XCTest
@testable import VisitFlow

// Drawing pins (round 3, Part C): where a tap lands, how a pin closes its checklist item, what happens when a pin (or
// the record or photo behind it) is changed or deleted, that it all survives a crash, and that the package the app
// writes passes the Python validator.

private let pinDrawing = PinnedDrawing(fileID: "FILE-TEST-1", kind: .pdf, pages: 3, bytes: 1200, updatedAt: "2026-12-10T09:00:00Z")

/// A check-existing-drawings visit (remodel) in memory, with one photo to hang on pins.
private func pinVisit() throws -> MemoryVisitWriter {
    let w = MemoryVisitWriter(try modeDraft(.verifyDrawings, jobType: .remodel))
    try w.apply(.addPhoto(photo("IMG_050", items: [])))
    return w
}

/// A pin form at a made-up tap, ready to save except for what the test sets.
private func pinForm(_ item: String?, _ status: PinStatus?, page: Int = 2, x: Double = 0.25, y: Double = 0.5) -> PinForm {
    var f = PinForm(drawing: pinDrawing, page: page, at: .init(x: x, y: y))
    f.itemID = item; f.status = status; f.photos = ["IMG_050"]
    return f
}

@discardableResult
private func savePin(_ f: PinForm, _ w: VisitWriter, log: FlowLog = NoFlowLog()) throws -> DrawingPin {
    try DrawingPins.save(f, writer: w, engineerID: "ENG-0007", now: TestClock().now, log: log)
}

private func joistForm() -> MemberForm {
    var j = MemberForm(type: .joist, floorID: .first)
    j.location = "Over the made-up kitchen"; j.setNominal("2x8"); j.spacingIn.value = 16; j.spanFt.value = 12.1
    j.direction.value = .x; j.condition.value = .good
    return j
}

/// The Python validator on a package folder (this visit has no office questions, so none are passed).
private func pinValidator(_ dir: URL) throws -> (Int32, String) {
    let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    p.arguments = ["python3", repo.appendingPathComponent("tools/validator/validate_package.py").path, dir.path]
    let pipe = Pipe(); p.standardOutput = pipe; p.standardError = pipe
    try p.run()
    let out = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    p.waitUntilExit()
    return (p.terminationStatus, out)
}

final class PinGeometryTests: XCTestCase {
    func testTapBecomesFractionsOfThePageFromItsTopLeft() throws {
        // The page is shown at (100, 50), 400 wide and 200 high.
        let f = try XCTUnwrap(PinGeometry.fraction(tapX: 200, tapY: 100, pageX: 100, pageY: 50, pageWidth: 400, pageHeight: 200))
        XCTAssertEqual(f, .init(x: 0.25, y: 0.25))
        XCTAssertEqual(PinGeometry.fraction(tapX: 100, tapY: 50, pageX: 100, pageY: 50, pageWidth: 400, pageHeight: 200), .init(x: 0, y: 0))
        XCTAssertEqual(PinGeometry.fraction(tapX: 500, tapY: 250, pageX: 100, pageY: 50, pageWidth: 400, pageHeight: 200), .init(x: 1, y: 1))
    }

    func testTapOutsideThePageIsRefusedNeverMovedOntoIt() {
        for (x, y) in [(99.0, 100.0), (501, 100), (200, 49), (200, 251), (-5, -5)] {
            XCTAssertNil(PinGeometry.fraction(tapX: x, tapY: y, pageX: 100, pageY: 50, pageWidth: 400, pageHeight: 200), "\(x),\(y)")
        }
        XCTAssertNil(PinGeometry.fraction(tapX: 0, tapY: 0, pageX: 0, pageY: 0, pageWidth: 0, pageHeight: 200), "a page with no size")
        XCTAssertNil(PinGeometry.fraction(tapX: .nan, tapY: 0, pageX: 0, pageY: 0, pageWidth: 10, pageHeight: 10))
    }

    func testFractionsGoBackToTheSamePointAtAnyZoom() throws {
        // The same place on the page at two zoom levels and scroll positions gives the same fractions, and back.
        let small = try XCTUnwrap(PinGeometry.fraction(tapX: 130, tapY: 90, pageX: 10, pageY: 30, pageWidth: 300, pageHeight: 400))
        let big = try XCTUnwrap(PinGeometry.fraction(tapX: -200 + 360, tapY: -500 + 180, pageX: -200, pageY: -500, pageWidth: 900, pageHeight: 1200))
        XCTAssertEqual(small.x, big.x, accuracy: 1e-12); XCTAssertEqual(small.y, big.y, accuracy: 1e-12)
        let p = PinGeometry.point(small, pageX: -200, pageY: -500, pageWidth: 900, pageHeight: 1200)
        XCTAssertEqual(p.x, 160, accuracy: 1e-9); XCTAssertEqual(p.y, -320, accuracy: 1e-9)
    }

    func testPDFPageSpaceStartsAtTheBottomLeft() throws {
        // A letter page, 612 x 792 points, not rotated. PDF y grows upward: the top-left corner is (0, 792).
        func f(_ x: Double, _ y: Double, _ r: Int = 0) -> PinGeometry.Fraction? {
            PinGeometry.fraction(pdfX: x, pdfY: y, boxX: 0, boxY: 0, boxWidth: 612, boxHeight: 792, rotation: r)
        }
        XCTAssertEqual(f(0, 792), .init(x: 0, y: 0), "top-left")
        XCTAssertEqual(f(612, 0), .init(x: 1, y: 1), "bottom-right")
        XCTAssertEqual(f(153, 594), .init(x: 0.25, y: 0.25))
        XCTAssertNil(f(613, 10)); XCTAssertNil(f(10, -1)); XCTAssertNil(f(10, 793))
        XCTAssertNil(f(10, 10, 45), "only quarter turns")
        // A box that does not start at 0,0.
        XCTAssertEqual(PinGeometry.fraction(pdfX: 20, pdfY: 110, boxX: 10, boxY: 10, boxWidth: 100, boxHeight: 200, rotation: 0),
                       .init(x: 0.1, y: 0.5))
        XCTAssertNil(PinGeometry.fraction(pdfX: 5, pdfY: 110, boxX: 10, boxY: 10, boxWidth: 100, boxHeight: 200, rotation: 0))
    }

    func testRotatedPDFPageGivesFractionsOfThePageAsShown() throws {
        // Unrotated page corners (PDF space, w = 612, h = 792): bottom-left (0,0), top-left (0,792), top-right
        // (612,792), bottom-right (612,0). A page rotated 90 degrees clockwise shows its left edge at the top:
        // the unrotated bottom-left corner is the shown top-left corner.
        func f(_ x: Double, _ y: Double, _ r: Int) -> PinGeometry.Fraction? {
            PinGeometry.fraction(pdfX: x, pdfY: y, boxX: 0, boxY: 0, boxWidth: 612, boxHeight: 792, rotation: r)
        }
        XCTAssertEqual(f(0, 0, 90), .init(x: 0, y: 0)); XCTAssertEqual(f(0, 792, 90), .init(x: 1, y: 0))
        XCTAssertEqual(f(612, 792, 90), .init(x: 1, y: 1)); XCTAssertEqual(f(612, 0, 90), .init(x: 0, y: 1))
        // Upside down: the unrotated bottom-right corner is shown top-left.
        XCTAssertEqual(f(612, 0, 180), .init(x: 0, y: 0)); XCTAssertEqual(f(0, 792, 180), .init(x: 1, y: 1))
        // 270 clockwise: the unrotated top-right corner is shown top-left.
        XCTAssertEqual(f(612, 792, 270), .init(x: 0, y: 0)); XCTAssertEqual(f(0, 0, 270), .init(x: 1, y: 1))
        XCTAssertEqual(f(612, 792, -90), f(612, 792, 270)); XCTAssertEqual(f(100, 100, 360), f(100, 100, 0))
    }

    func testPDFPointRoundTripsForEveryRotation() throws {
        for r in [0, 90, 180, 270] {
            let f = try XCTUnwrap(PinGeometry.fraction(pdfX: 130, pdfY: 410, boxX: 12, boxY: 20, boxWidth: 600, boxHeight: 780, rotation: r))
            let p = try XCTUnwrap(PinGeometry.pdfPoint(f, boxX: 12, boxY: 20, boxWidth: 600, boxHeight: 780, rotation: r))
            XCTAssertEqual(p.x, 130, accuracy: 1e-9, "rotation \(r)"); XCTAssertEqual(p.y, 410, accuracy: 1e-9, "rotation \(r)")
        }
        XCTAssertNil(PinGeometry.pdfPoint(.init(x: 0.5, y: 0.5), boxX: 0, boxY: 0, boxWidth: 1, boxHeight: 1, rotation: 30))
        XCTAssertEqual(PinGeometry.markerSide(boxWidth: 612, boxHeight: 792), 15.3, accuracy: 1e-9)
        XCTAssertEqual(PinGeometry.markerSide(boxWidth: 100, boxHeight: 100), 14)
    }
}

/// Round 3 review: pins were about 10 pt on an iPhone and only the marker took a tap.
final class FixR3PinSizeTests: XCTestCase {
    /// A marker is the same size on screen at every zoom: at least 30 pt, its number in the system font.
    func testMarkerHasAFixedScreenSizeWhateverTheZoom() {
        XCTAssertGreaterThanOrEqual(PinGeometry.markerScreenSide, 30)
        for zoom in [0.1, 0.25, 0.5, 1, 2, 8] {
            let onPage = PinGeometry.markerSide(screenScale: zoom)
            XCTAssertEqual(onPage * zoom, PinGeometry.markerScreenSide, accuracy: 1e-9, "zoom \(zoom)")
        }
        XCTAssertEqual(PinGeometry.markerSide(screenScale: 0), PinGeometry.markerScreenSide, "no zoom known: 1 to 1")
    }

    /// A tap within 22 pt of a pin's centre opens it; the nearest wins; further away, nothing.
    func testTapWithin22PointsOpensTheNearestPin() {
        XCTAssertEqual(PinGeometry.tapRadius, 22)
        let pins = [("PIN-1", 100.0, 100.0), ("PIN-2", 130.0, 100.0)]
        XCTAssertEqual(PinGeometry.pin(atX: 100, y: 121, among: pins), "PIN-1")
        XCTAssertEqual(PinGeometry.pin(atX: 118, y: 100, among: pins), "PIN-2", "nearest wins")
        XCTAssertNil(PinGeometry.pin(atX: 100, y: 123, among: pins))
        XCTAssertNil(PinGeometry.pin(atX: 50, y: 50, among: []))
    }
}

/// Round 3 review: Cancel on a pin threw away what was typed unless photos were taken.
final class FixR3PinCancelTests: XCTestCase {
    func testTypedValuesCountAsChanges() {
        let drawing = PinnedDrawing(fileID: "FILE-TEST-1", kind: .pdf, pages: 1, bytes: 10, updatedAt: "2026-12-10T09:00:00Z")
        let start = PinForm(drawing: drawing, page: 1, at: .init(x: 0.5, y: 0.5))
        var f = start
        XCTAssertFalse(f.hasChanges(since: start))
        f.itemID = "FR-1"; f.status = .cantVerify; f.reason = "No access"
        XCTAssertTrue(f.hasChanges(since: start))
        var g = start
        g.note = "Made-up note"
        XCTAssertTrue(g.hasChanges(since: start))
        XCTAssertEqual(PinForm.discardTitle, "Discard this pin?")
    }
}

final class DrawingPinClosingTests: XCTestCase {
    func testNumbersAreStableAndNeverUsedAgain() throws {
        let w = try pinVisit()
        XCTAssertEqual(try savePin(pinForm("FR-1", .confirmed), w).id, "PIN-1")
        XCTAssertEqual(try savePin(pinForm("FR-2", .confirmed), w).id, "PIN-2")
        try DrawingPins.remove("PIN-2", writer: w)
        let third = try savePin(pinForm("FR-3", .confirmed), w)
        XCTAssertEqual(third.number, 3, "the deleted pin's number is not given again")
        try DrawingPins.remove("PIN-3", writer: w); try DrawingPins.remove("PIN-1", writer: w)
        XCTAssertEqual(w.draft.pins.count, 0)
        XCTAssertEqual(try savePin(pinForm("FR-1", .confirmed), w).id, "PIN-4")
        // Editing keeps the number and the place.
        var edit = PinForm(editing: w.draft.pins[0], drawing: pinDrawing); edit.note = "Checked from the crawl space"
        let edited = try savePin(edit, w)
        XCTAssertEqual(edited.id, "PIN-4"); XCTAssertEqual(edited.xFrac, 0.25); XCTAssertEqual(w.draft.pins.count, 1)
    }

    func testConfirmedPinClosesTheItemWithAReasonThatNamesThePin() throws {
        let w = try pinVisit()
        let fr1 = try XCTUnwrap(w.draft.checklist.first { $0.id == "FR-1" })
        XCTAssertEqual(ItemState.of(fr1, in: w.draft), .missing)
        try savePin(pinForm("FR-1", .confirmed), w)
        let p = try XCTUnwrap(w.draft.progress["FR-1"])
        // No value is typed for an "as drawn" pin, so the item is not "done": it is closed, and says by what.
        XCTAssertEqual(p.status, .closedWithReason)
        XCTAssertEqual(p.reason, "Confirmed as drawn: pin 1 on drawing FILE-TEST-1, page 2")
        XCTAssertEqual(p.closedByPins, ["PIN-1"]); XCTAssertEqual(p.captures, ["PIN-1"])
        XCTAssertTrue(ItemState.of(fr1, in: w.draft).isClosed)
        XCTAssertTrue(w.draft.structure.members.isEmpty, "the drawing's value is never typed into the package")
        let item = try XCTUnwrap(PackageAssembler.checklistFile(w.draft).items.first { $0.id == "FR-1" })
        XCTAssertEqual(item.closedByPins, ["PIN-1"]); XCTAssertEqual(item.status, .closedWithReason)
        XCTAssertTrue(String(decoding: try PackageJSON.encode(item), as: UTF8.self).contains("\"closed_by_pins\""))
        // The step card says so, with a tick; review counts it as closed, not as skipped.
        let card = try XCTUnwrap(StepTasks.groups(.structure, in: w.draft).flatMap(\.tasks).first { $0.id == "joists" })
        XCTAssertEqual(card.pinLabel, "Closed by pin 1"); XCTAssertTrue(card.pinConfirmed); XCTAssertFalse(card.status.isOpen)
        XCTAssertEqual(DrawingPins.pinClosedCount(w.draft), 1)
        XCTAssertEqual(DrawingPins.reviewLine(w.draft), "Checked on the drawings: 1 pin, 1 item closed by a pin")
        let review = ReviewModel(draft: w.draft, gate: BasicReviewGate())
        XCTAssertFalse(review.missingRequired.contains { $0.id == "FR-1" })
        XCTAssertEqual(review.counts.closed, 1)
        XCTAssertEqual(DrawingPins.countsLine(done: 2, closed: 1, in: w.draft), "2 done · 1 closed by a pin")
        try ReviewModel.close("RF-3", reason: "No chimney", writer: w)
        XCTAssertEqual(DrawingPins.countsLine(done: 2, closed: 2, in: w.draft), "2 done · 1 skipped · 1 closed by a pin")
        XCTAssertEqual(DrawingPins.countsLine(done: 2, closed: 0, in: try modeDraft(.full)), "2 done")
        // A card with one item pin-confirmed and another skipped by hand keeps the dash.
        try ReviewModel.close("FN-1", reason: "No access", writer: w); try ReviewModel.close("FN-2", reason: "No access", writer: w)
        try savePin(pinForm("FN-3", .confirmed), w)
        let mixed = try XCTUnwrap(StepTasks.groups(.structure, in: w.draft).flatMap(\.tasks).first { $0.id == "foundation" })
        XCTAssertEqual(mixed.pinLabel, "Closed by pin 2"); XCTAssertFalse(mixed.pinConfirmed)
        XCTAssertEqual(PackageChecker.drawingPins(w.draft), [])
    }

    func testCantVerifyNeedsAReasonAndClosesWithIt() throws {
        let w = try pinVisit()
        var f = pinForm("FN-3", .cantVerify)
        XCTAssertEqual(problems { try savePin(f, w) }, ["Say why it can't be verified."])
        XCTAssertNil(w.draft.drawingPins, "nothing is written when the pin can't be saved")
        f.reason = "Sill is behind drywall"
        try savePin(f, w)
        let p = try XCTUnwrap(w.draft.progress["FN-3"])
        XCTAssertEqual(p.status, .closedWithReason)
        XCTAssertEqual(p.reason, "Can't verify against the drawing: pin 1 on drawing FILE-TEST-1, page 2: Sill is behind drywall")
        XCTAssertEqual(p.closedByPins, ["PIN-1"])
        let card = StepTasks.groups(.structure, in: w.draft).flatMap(\.tasks).first { $0.itemIDs.contains("FN-3") }
        XCTAssertEqual(card?.pinConfirmed, false, "not everything on this card was confirmed")
    }

    func testDifferentPinSavesANormalRecordAndTheItemIsDoneByIt() throws {
        let w = try pinVisit()
        let before = w.draft
        // The pin sheet opens the checklist item's own typed form: the same form the Structure step uses.
        XCTAssertEqual(DrawingPins.correctionAction(for: "FR-1", in: w.draft), .members([.joist]))
        try FormSaver(writer: w, engineerID: "ENG-0007", now: { TestClock().now }).save(joistForm(), itemIDs: ["FR-1"])
        let c = try XCTUnwrap(DrawingPins.correction(before: before, after: w.draft))
        XCTAssertEqual(c.elementID, "J-1")
        XCTAssertEqual(c.values["spacing_in"], .number(16)); XCTAssertEqual(c.values["nominal"], .string("2x8"))
        XCTAssertNil(c.values["plies"], "a value the form filled in by itself was not entered by the engineer")
        XCTAssertNil(c.values["species_grade"], "can't-check fields are not values")
        var f = pinForm("FR-1", .different); f.setCorrection(c)
        let pin = try savePin(f, w)
        XCTAssertEqual(pin.elementIDs, ["J-1"]); XCTAssertEqual(pin.values, c.values)
        let p = try XCTUnwrap(w.draft.progress["FR-1"])
        XCTAssertEqual(p.status, .done, "done through the record, the normal way")
        XCTAssertNil(p.closedByPins); XCTAssertNil(p.reason)
        XCTAssertEqual(p.captures, ["J-1", "PIN-1"])
        XCTAssertEqual(PackageChecker.drawingPins(w.draft), [])

        // The values live in the record. Change the record, and the pin's copy follows.
        var edit = MemberForm(editing: w.draft.structure.members[0]); edit.spacingIn.value = 24
        try FormSaver(writer: w, engineerID: "ENG-0007", now: { TestClock().now }).save(edit, itemIDs: ["FR-1"])
        XCTAssertEqual(w.draft.pins[0].values?["spacing_in"], .number(24))
        XCTAssertEqual(PackageChecker.drawingPins(w.draft), [])
        // The record can't be deleted from under the pin.
        XCTAssertEqual(Removal.blocker("J-1", in: w.draft),
                       "Pin 1 on a drawing says this is different from the drawing. Change or delete that pin first.")
        // Deleting the pin keeps the record (a real measurement), so the item stays done.
        try DrawingPins.remove("PIN-1", writer: w)
        XCTAssertEqual(w.draft.progress["FR-1"]?.status, .done); XCTAssertEqual(w.draft.progress["FR-1"]?.captures, ["J-1"])
        XCTAssertEqual(w.draft.structure.members.count, 1)
        XCTAssertNil(Removal.blocker("J-1", in: w.draft))
    }

    func testDifferentWithoutATypedFormIsSaidInWords() throws {
        let w = try pinVisit()
        // REM-2 is ticked by hand on its step: there is no typed form to reuse.
        XCTAssertNil(DrawingPins.correctionAction(for: "REM-2", in: w.draft))
        var f = pinForm("REM-2", .different)
        XCTAssertEqual(problems { try savePin(f, w) }, ["Enter what you found, or say in a note what is different."])
        f.note = "Joists above this wall run the other way than drawn"
        try savePin(f, w)
        let p = try XCTUnwrap(w.draft.progress["REM-2"])
        XCTAssertEqual(p.status, .closedWithReason)
        XCTAssertEqual(p.reason, "Different from the drawing: pin 1 on drawing FILE-TEST-1, page 2, see the pin's note and photo")
        XCTAssertNil(w.draft.pins[0].values)
        XCTAssertEqual(PackageChecker.drawingPins(w.draft), [])
    }

    func testEvidenceBeatsAPinAndComesBackWhenTheEvidenceGoes() throws {
        let w = try pinVisit()
        // A rule item: ST-2 is done by a property line with a distance.
        try savePin(pinForm("ST-2", .confirmed), w)
        XCTAssertEqual(w.draft.progress["ST-2"]?.status, .closedWithReason)
        var line = PropertyLineForm(side: .front).forVisit(w.draft)
        line.distanceFt.value = 20; line.identifiedBy = .fence
        try FormSaver(writer: w, engineerID: "ENG-0007", now: { TestClock().now }).save(line, itemIDs: ["ST-2"])
        var p = try XCTUnwrap(w.draft.progress["ST-2"])
        XCTAssertEqual(p.status, .done, "the package now holds the evidence itself")
        XCTAssertNil(p.closedByPins); XCTAssertNil(p.reason)
        XCTAssertTrue(p.captures.contains("PIN-1") && p.captures.contains("PL-1"))
        // Delete the record: the pin closes the item again.
        try Removal.remove("PL-1", writer: w)
        p = try XCTUnwrap(w.draft.progress["ST-2"])
        XCTAssertEqual(p.status, .closedWithReason); XCTAssertEqual(p.closedByPins, ["PIN-1"])
    }

    func testRemovingAPinReopensItsItemUnlessAnotherPinStillClosesIt() throws {
        let w = try pinVisit()
        try savePin(pinForm("FR-2", .confirmed), w)
        var second = pinForm("FR-2", .cantVerify, page: 3); second.reason = "Attic hatch is painted shut"
        try savePin(second, w)
        var p = try XCTUnwrap(w.draft.progress["FR-2"])
        XCTAssertEqual(p.closedByPins, ["PIN-1", "PIN-2"])
        XCTAssertEqual(p.reason, "Confirmed as drawn: pin 1 on drawing FILE-TEST-1, page 2; Can't verify against the "
                       + "drawing: pin 2 on drawing FILE-TEST-1, page 3: Attic hatch is painted shut")
        let card = StepTasks.groups(.structure, in: w.draft).flatMap(\.tasks).first { $0.id == "ceiling" }
        XCTAssertEqual(card?.pinLabel, "Closed by pins 1 and 2")

        try DrawingPins.remove("PIN-1", writer: w)
        p = try XCTUnwrap(w.draft.progress["FR-2"])
        XCTAssertEqual(p.status, .closedWithReason); XCTAssertEqual(p.closedByPins, ["PIN-2"]); XCTAssertEqual(p.captures, ["PIN-2"])
        XCTAssertTrue(p.reason?.hasPrefix("Can't verify") ?? false)

        try DrawingPins.remove("PIN-2", writer: w)
        p = try XCTUnwrap(w.draft.progress["FR-2"])
        XCTAssertEqual(p, ItemProgress(status: .notDone, reason: nil, captures: []), "open again, nothing left behind")
        XCTAssertNil(StepTasks.groups(.structure, in: w.draft).flatMap(\.tasks).first { $0.id == "ceiling" }?.pinLabel)
        XCTAssertEqual(PackageChecker.drawingPins(w.draft), [])
    }

    func testEditingAPinMovesItsClosureToTheNewItemOrStatus() throws {
        let w = try pinVisit()
        let pin = try savePin(pinForm("FR-1", .confirmed), w)
        // Another item.
        var edit = PinForm(editing: pin, drawing: pinDrawing); edit.itemID = "FR-3"
        try savePin(edit, w)
        XCTAssertEqual(w.draft.progress["FR-1"], ItemProgress(), "the first item is open again")
        XCTAssertEqual(w.draft.progress["FR-3"]?.closedByPins, ["PIN-1"])
        // Another status.
        edit = PinForm(editing: w.draft.pins[0], drawing: pinDrawing); edit.status = .cantVerify; edit.reason = "Covered by a soffit"
        try savePin(edit, w)
        XCTAssertEqual(w.draft.progress["FR-3"]?.reason,
                       "Can't verify against the drawing: pin 1 on drawing FILE-TEST-1, page 2: Covered by a soffit")
        // To a note only: nothing is closed any more.
        edit = PinForm(editing: w.draft.pins[0], drawing: pinDrawing); edit.itemID = nil; edit.note = "Crack in the slab here"
        let note = try savePin(edit, w)
        XCTAssertNil(note.status); XCTAssertNil(note.reason)
        XCTAssertEqual(w.draft.progress["FR-3"], ItemProgress())
        XCTAssertEqual(DrawingPins.title(note, in: w.draft), "Pin 1: note")
    }

    func testAReasonTheEngineerGaveIsNeverReplacedByAPin() throws {
        let w = try pinVisit()
        try ReviewModel.close("RF-3", reason: "No chimney", writer: w)
        try savePin(pinForm("RF-3", .confirmed), w)
        var p = try XCTUnwrap(w.draft.progress["RF-3"])
        XCTAssertEqual(p.reason, "No chimney"); XCTAssertNil(p.closedByPins); XCTAssertEqual(p.captures, ["PIN-1"])
        try DrawingPins.remove("PIN-1", writer: w)
        p = try XCTUnwrap(w.draft.progress["RF-3"])
        XCTAssertEqual(p.status, .closedWithReason); XCTAssertEqual(p.reason, "No chimney"); XCTAssertEqual(p.captures, [])

        // "Undo skip" on a pin-closed item is refused (the pin would close it again): the pin is changed instead.
        try savePin(pinForm("FR-1", .confirmed), w)
        XCTAssertEqual(problems { try ReviewModel.reopen("FR-1", writer: w) },
                       ["Closed by pin 2. Open the drawing and change or delete the pin to reopen this."])
        // The engineer's own reason on top of a pin closure takes over.
        try ReviewModel.close("FR-1", reason: "Not in the work area", writer: w)
        XCTAssertNil(w.draft.progress["FR-1"]?.closedByPins)
        try AutoProgress.apply(w)
        XCTAssertEqual(w.draft.progress["FR-1"]?.reason, "Not in the work area")
    }

    func testFreeNotePinNeedsANoteAndTouchesNoItem() throws {
        let w = try pinVisit()
        var f = pinForm(nil, nil)
        XCTAssertEqual(problems { try savePin(f, w) }, ["A pin with no checklist item needs a note."])
        f.note = "Water stain on the ceiling here"
        let pin = try savePin(f, w)
        XCTAssertNil(pin.itemID); XCTAssertNil(pin.status)
        XCTAssertTrue(w.draft.progress.values.allSatisfy { $0.captures.isEmpty && $0.status == .notDone })
        XCTAssertEqual(PackageChecker.drawingPins(w.draft), [])
        XCTAssertEqual(DrawingPins.reviewLine(w.draft), "Checked on the drawings: 1 pin, 0 items closed by a pin")
    }

    func testEveryPinAsksForAPhotoOrWhyThereIsNone() throws {
        let w = try pinVisit()
        var f = pinForm("FR-1", .confirmed); f.photos = []
        XCTAssertEqual(problems { try savePin(f, w) }, ["Take a photo, or say why there is none."])
        f.photoNullReason = "Too dark to photograph"
        XCTAssertEqual(try savePin(f, w).photoNullReason, "Too dark to photograph")
        // A photo deleted afterwards leaves the pin without one: finishing is blocked, with the pin named.
        try savePin(pinForm("FR-2", .confirmed), w)
        XCTAssertEqual(DrawingPins.sealBlockers(w.draft), [])
        try Removal.removeMedia("IMG_050", writer: w)
        XCTAssertEqual(w.draft.pins[1].photos, [])
        XCTAssertEqual(DrawingPins.sealBlockers(w.draft), ["Pin 2: Take a photo, or say why there is none."])
        let outcome = BasicReviewGate().evaluate(w.draft).addingFloorPlanChecks(w.draft)
        XCTAssertTrue(outcome.blocking.contains("Pin 2: Take a photo, or say why there is none."))
        XCTAssertEqual(outcome.targets["Pin 2: Take a photo, or say why there is none."]?.step, .drawings)
        XCTAssertFalse(PackageChecker.drawingPins(w.draft).isEmpty, "the package check agrees")
    }

    func testAPinIsOnlyEverOnThePage() throws {
        let w = try pinVisit()
        // The journal itself refuses a place outside the page, whoever asks.
        let off = DrawingPin(id: "PIN-1", number: 1, drawingFileID: "FILE-TEST-1", page: 1, xFrac: 1.2, yFrac: 0.5,
                             itemID: nil, status: nil, recordedBy: "ENG-0007", recordedAt: "2026-12-18T17:00:00Z", note: "x")
        XCTAssertThrowsError(try w.apply(.upsertPin(off, drawing: pinDrawing))) { XCTAssertEqual($0 as? VisitChangeError, .pinOutsidePage) }
        var zero = off; zero.xFrac = 0.5; zero.page = 0
        XCTAssertThrowsError(try w.apply(.upsertPin(zero, drawing: pinDrawing)))
        // A page past the end of the drawing, and an office question as the item, are refused by the form.
        XCTAssertEqual(problems { try savePin(pinForm("FR-1", .confirmed, page: 4), w) },
                       ["The pin is not on the page. Delete it and tap the drawing again."])
        XCTAssertEqual(problems { try savePin(pinForm("NOPE-1", .confirmed), w) }, ["That checklist item is not in this visit."])
        XCTAssertNil(w.draft.drawingPins)
        // The tap is stored to 5 decimal places.
        let f = PinForm(drawing: pinDrawing, page: 1, at: .init(x: 0.123456789, y: 1.0 / 3))
        XCTAssertEqual(f.xFrac, 0.12346); XCTAssertEqual(f.yFrac, 0.33333)
    }

    func testChangingTheVisitTypeKeepsPinsAndWhatTheyClosed() throws {
        let w = try pinVisit()
        try savePin(pinForm("FR-1", .confirmed), w)
        try savePin(pinForm("WT-1", .confirmed), w)      // an item this visit type made optional (a form: D-R3-2)
        let before = w.draft
        try VisitModes.change(w, to: .full)
        // The step is gone from the list, the pins and their closures are not.
        XCTAssertFalse(VisitSteps.plan(w.draft).all.contains(.drawings))
        XCTAssertEqual(w.draft.drawingPins, before.drawingPins)
        XCTAssertEqual(w.draft.progress["FR-1"], before.progress["FR-1"])
        XCTAssertEqual(w.draft.progress["WT-1"]?.closedByPins, ["PIN-2"])
        XCTAssertEqual(w.draft.checklist.first { $0.id == "WT-1" }?.required, true, "needed again, and still closed by its pin")
        XCTAssertNotNil(w.draft.drawingPinsFile, "the file is written in any visit type")
        XCTAssertEqual(PackageChecker.drawingPins(w.draft), [])
        XCTAssertEqual(StepTasks.groups(.structure, in: w.draft).flatMap(\.tasks).first { $0.id == "joists" }?.pinLabel, "Closed by pin 1")
        // A pin can still be deleted there (from the review's pin line there is no way in, so by code here), and the
        // item reopens; back in the check-drawings type the step and the remaining pin are there again.
        try DrawingPins.remove("PIN-1", writer: w)
        XCTAssertEqual(w.draft.progress["FR-1"], ItemProgress())
        try VisitModes.change(w, to: .verifyDrawings)
        XCTAssertTrue(VisitSteps.plan(w.draft).required.contains(.drawings))
        XCTAssertEqual(w.draft.pins.map(\.id), ["PIN-2"])
        XCTAssertEqual(w.draft.progress["WT-1"]?.closedByPins, ["PIN-2"])
    }

    func testFinishedVisitAcceptsNoPinChange() throws {
        let w = try pinVisit()
        try savePin(pinForm("FR-1", .confirmed), w)
        var d = w.draft; d.state = .sealed
        let sealed = MemoryVisitWriter(d)
        XCTAssertEqual(problems { try savePin(pinForm("FR-2", .confirmed), sealed) }, [DrawingPins.lockedMessage])
        XCTAssertEqual(problems { try DrawingPins.remove("PIN-1", writer: sealed) }, [DrawingPins.lockedMessage])
        XCTAssertEqual(sealed.draft.pins.count, 1)
    }

    func testItemPickerListsOpenItemsAndOnesThatAlreadyHaveAPin() throws {
        let w = try pinVisit()
        let all = DrawingPins.itemChoices(w.draft)
        XCTAssertTrue(all.contains { $0.id == "FR-1" && $0.title == "Floor joists" && $0.section == "Framing" })
        XCTAssertEqual(DrawingPins.itemChoices(w.draft, search: "anchor bolts").map(\.id), ["FN-3"])
        // The plain title, the checklist's own title and the section are all searched.
        XCTAssertEqual(DrawingPins.itemChoices(w.draft, search: "  FRAMING ").map(\.id), ["FR-1", "FR-2", "FR-3", "FR-4", "REM-2"])
        // Closed by hand: not offered. Closed by a pin: still offered, so a second pin can go on it.
        try ReviewModel.close("FR-3", reason: "Not in the work area", writer: w)
        let pin = try savePin(pinForm("FR-1", .confirmed), w)
        let now = DrawingPins.itemChoices(w.draft, search: "framing")
        XCTAssertEqual(now.map(\.id), ["FR-1", "FR-2", "FR-4", "REM-2"])
        XCTAssertEqual(now[0].detail, "Pin 1")
        XCTAssertEqual(DrawingPins.title(pin, in: w.draft), "Pin 1: Floor joists, as drawn")
        // Office questions are answered on their own step, never by a pin.
        let qs = try SiteQuestionsFormat.readQuestions(Data(DemoData.sampleQuestionsJSON.utf8))
        let withQuestions = try modeDraft(.verifyDrawings, jobType: .remodel, questions: qs)
        XCTAssertFalse(DrawingPins.itemChoices(withQuestions).contains { $0.section == "Plan gen questions" })
        let q = try XCTUnwrap(withQuestions.checklist.first { $0.source == .planGen })
        XCTAssertEqual(pinForm(q.id, .confirmed).problems(in: withQuestions).map(\.message),
                       ["Office questions are answered on their own step."])
    }

    func testWhichTypedFormADifferentPinUses() throws {
        let d = try pinVisit().draft
        XCTAssertEqual(DrawingPins.correctionAction(for: "FN-3", in: d), .foundation)
        XCTAssertEqual(DrawingPins.correctionAction(for: "ST-2", in: d), .propertyLines)
        XCTAssertEqual(DrawingPins.correctionAction(for: "UT-1", in: d), .utility(.electricalPanel))
        XCTAssertEqual(DrawingPins.correctionAction(for: "BLD-2", in: d), .building(id: "B-1"))
        XCTAssertNil(DrawingPins.correctionAction(for: "ARR-1", in: d), "a photo item has no typed form")
        XCTAssertNil(DrawingPins.correctionAction(for: "RM-3", in: d), "blocked until a room is scanned")
        XCTAssertNil(DrawingPins.correctionAction(for: "NOPE", in: d))
        // Nothing changed (the form was cancelled): no correction.
        XCTAssertNil(DrawingPins.correction(before: d, after: d))
        // An edited record: only the fields that changed.
        let w = MemoryVisitWriter(d)
        try FormSaver(writer: w, engineerID: "ENG-0007", now: { TestClock().now }).save(joistForm(), itemIDs: ["FR-1"])
        let before = w.draft
        var edit = MemberForm(editing: w.draft.structure.members[0]); edit.spanFt.value = 13
        try FormSaver(writer: w, engineerID: "ENG-0007", now: { TestClock().now }).save(edit, itemIDs: ["FR-1"])
        XCTAssertEqual(DrawingPins.correction(before: before, after: w.draft), PinCorrection(elementID: "J-1", values: ["span_ft": .number(13)]))
    }

    func testDrawingCardsAndTheStep() throws {
        let w = try pinVisit()
        func file(_ id: String, _ type: String, path: String?) -> CachedFile {
            CachedFile(fileID: id, label: "Sheet \(id)", kind: "plans", contentType: type, relativePath: path, bytes: 900,
                       updatedAt: "2026-12-10T09:00:00Z")
        }
        let files = [file("FILE-TEST-1", "application/pdf", path: "files/a.pdf"), file("FILE-TEST-2", "image/png", path: "files/b.png"),
                     file("FILE-TEST-3", "application/pdf", path: nil), file("FILE-TEST-4", "application/zip", path: "files/c.zip")]
        try savePin(pinForm("FR-1", .confirmed), w)
        let cards = DrawingPins.cards(files, in: w.draft)
        XCTAssertEqual(cards.map(\.fileID), ["FILE-TEST-1", "FILE-TEST-2"], "downloaded PDFs and images only")
        XCTAssertEqual(cards.map(\.detail), ["1 pin", "No pins yet"]); XCTAssertEqual(cards.map(\.isPDF), [true, false])
        XCTAssertEqual(DrawingPins.cards([], in: w.draft), [])
        // The version of the drawing, never its name.
        XCTAssertEqual(DrawingPins.pinned(files[0], pages: 3),
                       PinnedDrawing(fileID: "FILE-TEST-1", kind: .pdf, pages: 3, bytes: 900, updatedAt: "2026-12-10T09:00:00Z"))
        var old = files[1]; old.bytes = nil; old.updatedAt = nil
        let unknown = DrawingPins.pinned(old, pages: nil)
        XCTAssertEqual(unknown.kind, .image)
        XCTAssertEqual(Set(unknown.nullReasons.keys), ["pages", "bytes", "updated_at"], "unknown = null with a reason")
        XCTAssertFalse(String(decoding: try PackageJSON.encode(unknown), as: UTF8.self).contains("Sheet"))

        // The step: third in a check-existing-drawings visit, never blocking, done once there is a pin.
        XCTAssertEqual(VisitSteps.positionTitle(of: .drawings, in: .verifyDrawings), "Step 3 of 8")
        XCTAssertEqual(VisitStep.building.next(in: .verifyDrawings), .drawings)
        XCTAssertEqual(VisitStep.drawings.next(in: .verifyDrawings), .structure)
        XCTAssertNil(VisitSteps.position(of: .drawings, in: .full))
        XCTAssertEqual(VisitSteps.progress(of: .drawings, in: w.draft), StepProgress(step: .drawings, state: .done, missing: []))
        XCTAssertEqual(VisitSteps.progress(of: .drawings, in: try modeDraft(.verifyDrawings)).state, .notStarted)
        XCTAssertEqual(StepTasks.groups(.drawings, in: w.draft), [])
        XCTAssertEqual(StepTasks.openCount(.drawings, in: w.draft), 0)
        XCTAssertEqual(DrawingPins.pins(on: "FILE-TEST-1", page: 2, in: w.draft).map(\.number), [1])
        XCTAssertEqual(DrawingPins.pins(on: "FILE-TEST-1", page: 1, in: w.draft), [])
    }

    func testLogsCarryIDsAndCountsOnly() throws {
        let w = try pinVisit(), log = MemoryFlowLog()
        var f = pinForm("FN-3", .cantVerify, x: 0.61803, y: 0.31416); f.reason = "Behind drywall"; f.note = "Ask the owner"
        let pin = try savePin(f, w, log: log)
        var edit = PinForm(editing: pin, drawing: pinDrawing); edit.reason = "Behind new drywall"
        try savePin(edit, w, log: log)
        try savePin(PinForm(editing: w.draft.pins[0], drawing: pinDrawing), w, log: log)   // unchanged: nothing written
        try DrawingPins.remove("PIN-1", writer: w, log: log)
        XCTAssertEqual(log.names, [.capturePinAdded, .capturePinChanged, .capturePinRemoved])
        XCTAssertEqual(log.events[0].fields, ["visit_id": "V20261218-K7Q2M9XA", "project_number": "0000000001", "pin_id": "PIN-1",
                                             "item_id": "FN-3", "status": "cant_verify", "photos": "1", "pins": "1"])
        XCTAssertEqual(log.events[2].fields["pins"], "0")
        XCTAssertEqual(log.forbiddenFieldsLogged, [])
        let text = log.events.flatMap { $0.fields.values }.joined(separator: " ")
        for secret in ["0.61803", "0.31416", "FILE-TEST-1", "drywall", "owner"] { XCTAssertFalse(text.contains(secret), secret) }
    }
}

final class DrawingPinPackageTests: XCTestCase {
    var dir: URL!
    override func setUp() { dir = tempDir() }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    private let photoFile = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("samples/packages/0000000001/V20261218-K7Q2M9XA/photos/IMG_001.jpg")

    func addPhoto(_ w: VisitWriter, _ id: String, items: [String] = []) throws {
        try w.importFile(from: photoFile, to: PackageFormat.photoImage(id))
        try w.apply(.addPhoto(photo(id, items: items)))
    }

    func testModelsReadAndWriteTheFileShape() throws {
        let pin = DrawingPin(id: "PIN-3", number: 3, drawingFileID: "FILE-TEST-1", page: 2, xFrac: 0.25, yFrac: 0.5,
                             itemID: "FR-1", status: .confirmed, photos: ["IMG_050"], recordedBy: "ENG-0007",
                             recordedAt: "2026-12-18T17:00:00Z")
        let text = String(decoding: try PackageJSON.encode(pin), as: UTF8.self)
        for key in ["drawing_file_id", "x_frac", "y_frac", "item_id", "element_ids", "recorded_by", "recorded_at"] {
            XCTAssertTrue(text.contains("\"\(key)\""), key)
        }
        XCTAssertTrue(text.contains("\"values\" : null") && text.contains("\"reason\" : null") && text.contains("\"note\" : null"),
                      "empty is an explicit null")
        XCTAssertFalse(text.contains("photo_null_reason") || text.contains("carried_from_visit"), "left out when not needed")
        XCTAssertEqual(try JSONDecoder().decode(DrawingPin.self, from: Data(text.utf8)), pin)
        // A visit saved before pins existed still opens, and has none.
        var d = try modeDraft(.verifyDrawings)
        d.progress["FR-1"] = ItemProgress(status: .done, captures: ["J-1"])
        var tree = try XCTUnwrap(try PackageJSON.tree(d).objectValue)
        tree["drawingPins"] = nil
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(JSONValue.object(tree)), as: UTF8.self).contains("closedByPins"))
        let old = try JSONDecoder().decode(VisitDraft.self, from: JSONEncoder().encode(JSONValue.object(tree)))
        XCTAssertEqual(old.pins, []); XCTAssertNil(old.drawingPinsFile); XCTAssertEqual(old.nextPinNumber, 1)
        XCTAssertNil(old.progress["FR-1"]?.closedByPins)
        // The change survives the journal's encoding.
        let change = VisitChange.upsertPin(pin, drawing: pinDrawing)
        XCTAssertEqual(try JSONDecoder().decode(VisitChange.self, from: JSONEncoder().encode(change)), change)
    }

    func testPinsSurviveAnAppKill() throws {
        let store = VisitStore(root: dir.appendingPathComponent("Visits"))
        let w = try store.create(try modeDraft(.verifyDrawings, jobType: .remodel))
        try addPhoto(w, "IMG_050")
        try savePin(pinForm("FR-1", .confirmed), w)
        var second = pinForm("FN-3", .cantVerify); second.reason = "Behind drywall"
        try savePin(second, w)
        try DrawingPins.remove("PIN-2", writer: w)
        let before = w.draft

        // The app is killed: a new store reads the snapshot and replays the journal.
        let again = try VisitStore(root: dir.appendingPathComponent("Visits")).open(visitID: before.visitID)
        XCTAssertEqual(again.draft.drawingPins, before.drawingPins)
        XCTAssertEqual(again.draft.pins.map(\.id), ["PIN-1"])
        XCTAssertEqual(again.draft.progress["FR-1"]?.closedByPins, ["PIN-1"])
        XCTAssertEqual(again.draft.progress["FN-3"], ItemProgress(), "the deleted pin's item is open again after the restart too")
        XCTAssertEqual(try savePin(pinForm("FN-3", .confirmed), again).id, "PIN-3", "numbers are not reused after a restart")
    }

    func testVisitWithPinsSealsAssemblesAndPassesTheValidator() throws {
        let clock = TestClock()
        let store = VisitStore(root: dir.appendingPathComponent("Visits"))
        let w = try store.create(try modeDraft(.verifyDrawings, jobType: .remodel))
        let saver = FormSaver(writer: w, engineerID: "ENG-0007", now: { clock.now })
        try Arrive.record(w, fix: GPSFix(lat: 37, lon: -122, accuracyM: 6), now: clock.now)
        try addPhoto(w, "IMG_001", items: ["ARR-1"]); try addPhoto(w, "IMG_002", items: ["ARR-2"])
        try addPhoto(w, "IMG_050"); try addPhoto(w, "IMG_051")
        var b = BuildingForm(editing: w.draft.floorplan.buildings[0]); b.fillOriginForTest(); b.northAngleDeg.value = 90
        try saver.save(b)

        // Five pins: as drawn, different (typed), can't verify, a second pin on one item, and a free note.
        try savePin(pinForm("FR-2", .confirmed), w)
        let before = w.draft
        try saver.save(joistForm(), itemIDs: ["FR-1"])
        var different = pinForm("FR-1", .different, page: 1, x: 0.7, y: 0.2)
        different.setCorrection(try XCTUnwrap(DrawingPins.correction(before: before, after: w.draft)))
        different.photos = ["IMG_051"]
        try savePin(different, w)
        var cant = pinForm("FN-3", .cantVerify, page: 3); cant.reason = "Sill is behind drywall"; cant.photos = []
        cant.photoNullReason = "Nothing to see in a photo"
        try savePin(cant, w)
        try savePin(pinForm("FR-2", .confirmed, page: 3, x: 0.1, y: 0.9), w)
        var note = pinForm(nil, nil, page: 1, x: 0, y: 1); note.note = "Hairline crack in the slab at this corner"
        try savePin(note, w)
        // Floor levels are as drawn: no floor record is typed. Finishing writes the floors with the pin's reason.
        try savePin(pinForm("FL-1", .confirmed, page: 3, x: 0.4, y: 0.4), w)
        XCTAssertEqual(w.draft.pins.map(\.id), ["PIN-1", "PIN-2", "PIN-3", "PIN-4", "PIN-5", "PIN-6"])
        XCTAssertTrue(w.draft.floorplan.floors.isEmpty)

        // Everything else is closed the normal way.
        let gate = RealReviewGate()
        for r in ReviewModel(draft: w.draft, gate: gate).missingRequired { try ReviewModel.close(r.id, reason: "Not in the work area", writer: w) }
        XCTAssertEqual(ReviewModel(draft: w.draft, gate: gate).outcome.blocking, [])
        clock.advance(1800)
        try ReviewModel.seal(w, gate: gate, now: clock.now)

        let session = try store.open(visitID: w.draft.visitID)
        XCTAssertEqual(PackageChecker.check(draft: session.draft, fileExists: { session.hasFile($0) }), [])
        let pkg = try PackageAssembler.assemble(session: session, timeZone: TimeZone(identifier: "UTC")!)
        let (code, out) = try pinValidator(pkg.directory)
        XCTAssertEqual(code, 0, out)
        XCTAssertTrue(pkg.manifest.files.contains { $0.path == "drawing_pins.json" && $0.contentType == "application/json" })

        let file = try JSONDecoder().decode(DrawingPinsFile.self, from: Data(contentsOf: pkg.fileURL(PackageFormat.drawingPins)))
        XCTAssertEqual(file.visitID, w.draft.visitID); XCTAssertEqual(file.projectNumber, "0000000001")
        XCTAssertEqual(file.drawings, [pinDrawing])
        XCTAssertEqual(file.pins.map(\.status), [.confirmed, .different, .cantVerify, .confirmed, nil, .confirmed])
        let fp = try JSONDecoder().decode(FloorplanFile.self, from: Data(contentsOf: pkg.fileURL(PackageFormat.floorplan)))
        XCTAssertEqual(fp.floors.map(\.id), ["first"])
        XCTAssertNil(fp.floors[0].values.levelFt, "nobody measured it, so no value is written")
        XCTAssertEqual(Set(fp.floors[0].evidence.nullReasons.values), ["Confirmed as drawn: pin 6 on drawing FILE-TEST-1, page 3"])
        XCTAssertEqual(file.pins[1].elementIDs, ["J-1"]); XCTAssertEqual(file.pins[1].values?["spacing_in"], .number(16))
        let cl = try JSONDecoder().decode(ChecklistFile.self, from: Data(contentsOf: pkg.fileURL(PackageFormat.checklist)))
        func item(_ id: String) -> ChecklistFile.Item? { cl.items.first { $0.id == id } }
        XCTAssertEqual(item("FR-2")?.closedByPins, ["PIN-1", "PIN-4"]); XCTAssertEqual(item("FR-2")?.status, .closedWithReason)
        XCTAssertEqual(item("FR-1")?.status, .done); XCTAssertNil(item("FR-1")?.closedByPins)
        XCTAssertEqual(item("FR-1")?.captures, ["J-1", "PIN-2"])
        XCTAssertEqual(item("FN-3")?.closedByPins, ["PIN-3"])
        XCTAssertNil(item("RF-3")?.closedByPins, "closed by hand: no pins named")
        XCTAssertEqual(pkg.manifest.checklistSummary, Manifest.ChecklistSummary(items: cl.items))

        // A correction carries the pins, with where they came from; an unchanged pin keeps who and when.
        let c = try startCorrection(from: session, newVisitID: "V20261222-P3R8T2WC", in: store)
        XCTAssertEqual(c.draft.pins.count, 6)
        XCTAssertTrue(c.draft.pins.allSatisfy { $0.carriedFromVisit == w.draft.visitID })
        XCTAssertEqual(c.draft.nextPinNumber, 7)
        let same = try DrawingPins.save(PinForm(editing: c.draft.pins[0], drawing: pinDrawing), writer: c, engineerID: "ENG-0009",
                                        now: clock.now.addingTimeInterval(86_400))
        XCTAssertEqual(same.recordedBy, "ENG-0007"); XCTAssertEqual(same.carriedFromVisit, w.draft.visitID)
        var changed = PinForm(editing: c.draft.pins[0], drawing: pinDrawing); changed.note = "Looked again"
        let fresh = try DrawingPins.save(changed, writer: c, engineerID: "ENG-0009", now: clock.now.addingTimeInterval(86_400))
        XCTAssertEqual(fresh.recordedBy, "ENG-0009"); XCTAssertNil(fresh.carriedFromVisit)
    }

    func testVisitWithoutPinsWritesNoPinFile() throws {
        let d = try modeDraft(.verifyDrawings)
        XCTAssertNil(d.drawingPinsFile)
        XCTAssertEqual(PackageChecker.drawingPins(d), [])
        // All pins deleted again: still no file.
        let w = MemoryVisitWriter(d)
        try w.apply(.addPhoto(photo("IMG_050", items: [])))
        try savePin(pinForm("FR-1", .confirmed), w); try DrawingPins.remove("PIN-1", writer: w)
        XCTAssertNil(w.draft.drawingPinsFile)
    }

    func testPackageCheckerMirrorsTheValidatorsPinRules() throws {
        let w = try pinVisit()
        try FormSaver(writer: w, engineerID: "ENG-0007", now: { TestClock().now }).save(joistForm(), itemIDs: ["FR-1"])
        try savePin(pinForm("FR-2", .confirmed), w)
        XCTAssertEqual(PackageChecker.drawingPins(w.draft), [])
        func broken(_ edit: (inout VisitDraft) -> Void) -> [String] {
            var d = w.draft; edit(&d); return PackageChecker.drawingPins(d)
        }
        func pin(_ edit: @escaping (inout DrawingPin) -> Void) -> [String] { broken { edit(&$0.drawingPins!.pins[0]) } }
        func has(_ p: [String], _ text: String, line: UInt = #line) { XCTAssertTrue(p.contains { $0.contains(text) }, "\(p)", line: line) }
        has(pin { $0.xFrac = 1.01 }, "outside the page"); has(pin { $0.yFrac = -0.1 }, "outside the page")
        has(pin { $0.page = 0 }, "page must be 1 or more"); has(pin { $0.page = 4 }, "past the drawing's 3 page")
        has(pin { $0.drawingFileID = "FILE-OTHER" }, "not in the drawings list")
        has(pin { $0.itemID = "NOPE-1" }, "checklist item 'NOPE-1' is not in this visit")
        has(pin { $0.photos = ["IMG_999"] }, "photo 'IMG_999' is not in this visit")
        has(pin { $0.photos = [] }, "add a photo, or say why there is none")
        has(pin { $0.photoNullReason = "Too dark" }, "has a photo and a reason for no photo")
        has(pin { $0.values = ["spacing_in": .number(16)] }, "a confirmed pin has no values")
        has(pin { $0.reason = "x y z" }, "only a can't-verify pin has a reason")
        has(pin { $0.status = .cantVerify }, "can't verify needs a reason")
        has(pin { $0.status = nil }, "needs a status")
        has(pin { $0.status = .different }, "different needs the corrected values, or a note")
        has(pin { $0.status = .different; $0.values = ["spacing_in": .number(16)] }, "values without the record")
        has(pin { $0.status = .different; $0.elementIDs = ["J-1"] }, "copies no values")
        has(pin { $0.status = .different; $0.elementIDs = ["J-9"]; $0.values = ["spacing_in": .number(16)] }, "element 'J-9' does not exist")
        has(pin { $0.status = .different; $0.elementIDs = ["J-1"]; $0.values = ["spacing_in": .number(24)] },
            "'spacing_in' differs from element J-1")
        XCTAssertEqual(pin { $0.status = .different; $0.elementIDs = ["J-1"]; $0.values = ["spacing_in": .number(16)] }
            .filter { $0.hasPrefix("pin ") }, [], "equal to the record: fine")
        has(pin { $0.itemID = nil }, "a pin with no checklist item has no status")
        has(pin { $0.itemID = nil; $0.status = nil }, "needs a note")
        has(pin { $0.id = "PIN-7" }, "ID does not match number 1")
        has(broken { $0.drawingPins!.pins.append($0.drawingPins!.pins[0]) }, "pin ID is used twice")
        has(broken { var p = $0.drawingPins!.pins[0]; p.id = "PIN-2"; $0.drawingPins!.pins.append(p) }, "pin number 1 is used twice")
        has(broken { $0.drawingPins!.drawings[0].bytes = nil }, "'bytes' is null without a reason")
        has(broken { $0.drawingPins!.drawings[0].nullReasons = ["pages": "Not counted"] }, "reason given for 'pages'")
        // The checklist side.
        has(broken { $0.progress["FR-2"]?.closedByPins = ["PIN-9"] }, "closed by pin 'PIN-9', which is not in this visit")
        has(broken { $0.progress["FR-3"] = ItemProgress(status: .closedWithReason, reason: "x y z", closedByPins: ["PIN-1"]) },
            "closed by pin 'PIN-1', which is about another item")
        has(broken { $0.progress["FR-2"]?.status = .done }, "closed_by_pins on an item that is not closed with a reason")
        has(broken { $0.progress["FR-2"]?.closedByPins = [] }, "closed_by_pins is empty")
        has(broken { $0.progress["FR-3"] = ItemProgress(captures: ["PIN-8"]) }, "pin 'PIN-8' is not in this visit")
        // The whole-package check includes them, and scans pin text for phone numbers and emails.
        has(PackageChecker.check(draft: { var d = w.draft; d.drawingPins!.pins[0].note = "call 555-010-0199"; return d }(),
                                 fileExists: { _ in true }), "drawing_pins.json.pins[0].note: looks like a phone number")
    }
}
