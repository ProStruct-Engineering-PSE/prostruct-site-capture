import CaptureCore
import CaptureModels
import Foundation
import XCTest
@testable import VisitFlow

// Round 3 review, Part C (drawing pins): cases the first tests did not look at.

private let r3Drawing = PinnedDrawing(fileID: "FILE-TEST-1", kind: .pdf, pages: 3, bytes: 1200, updatedAt: "2026-12-10T09:00:00Z")

private func r3Visit() throws -> MemoryVisitWriter {
    let w = MemoryVisitWriter(try modeDraft(.verifyDrawings, jobType: .remodel))
    try w.apply(.addPhoto(photo("IMG_050", items: [])))
    return w
}

private func r3Form(_ item: String?, _ status: PinStatus?) -> PinForm {
    var f = PinForm(drawing: r3Drawing, page: 2, at: .init(x: 0.25, y: 0.5))
    f.itemID = item; f.status = status; f.photos = ["IMG_050"]
    return f
}

final class Review3PinTests: XCTestCase {
    /// A rule item (BLD-2: north angle on every building) that a pin had closed, then gets its evidence: it must end
    /// exactly as it would have without the pin, with the rule's captures (the building), plus the pin's ID.
    func testReview3_EvidenceOverAPinKeepsTheRulesCaptures() throws {
        let saverClock = TestClock()
        // Without a pin: what the rule writes.
        let plain = try r3Visit()
        var b0 = BuildingForm(editing: plain.draft.floorplan.buildings[0]); b0.fillOriginForTest(); b0.northAngleDeg.value = 90
        try FormSaver(writer: plain, engineerID: "ENG-0007", now: { saverClock.now }).save(b0)
        let expected = try XCTUnwrap(plain.draft.progress["BLD-2"])
        XCTAssertEqual(expected.status, .done)
        XCTAssertFalse(expected.captures.isEmpty)

        // With a "confirmed" pin first.
        let w = try r3Visit()
        try DrawingPins.save(r3Form("BLD-2", .confirmed), writer: w, engineerID: "ENG-0007", now: saverClock.now)
        XCTAssertEqual(w.draft.progress["BLD-2"]?.closedByPins, ["PIN-1"])
        var b = BuildingForm(editing: w.draft.floorplan.buildings[0]); b.fillOriginForTest(); b.northAngleDeg.value = 90
        try FormSaver(writer: w, engineerID: "ENG-0007", now: { saverClock.now }).save(b)
        let p = try XCTUnwrap(w.draft.progress["BLD-2"])
        XCTAssertEqual(p.status, .done); XCTAssertNil(p.closedByPins)
        XCTAssertEqual(Set(p.captures), Set(expected.captures + ["PIN-1"]), "the evidence is named, as without a pin")
        // Deleting the pin leaves the item as if the pin had never been there.
        try DrawingPins.remove("PIN-1", writer: w)
        XCTAssertEqual(w.draft.progress["BLD-2"], expected)
    }

    /// "Edit what you found" on a pin that already has corrected values: the second edit changes one field. The pin
    /// keeps the fields entered the first time (they are still in the record) next to the new one.
    func testReview3_EditingTheCorrectionKeepsTheFieldsEnteredBefore() throws {
        var f = r3Form("FR-1", .different)
        f.setCorrection(PinCorrection(elementID: "J-1", values: ["spacing_in": .number(16), "nominal": .string("2x8")]))
        f.setCorrection(PinCorrection(elementID: "J-1", values: ["spacing_in": .number(24)]))
        XCTAssertEqual(f.values, ["spacing_in": .number(24), "nominal": .string("2x8")])
        // Another record: a fresh copy.
        f.setCorrection(PinCorrection(elementID: "J-2", values: ["span_ft": .number(11)]))
        XCTAssertEqual(f.elementIDs, ["J-2"]); XCTAssertEqual(f.values, ["span_ft": .number(11)])
    }

    /// Office questions are never pinned (PACKAGE_SCHEMA §4c): the pin sheet refuses, and so does the package check.
    func testReview3_PackageCheckRefusesAPinOnAnOfficeQuestion() throws {
        let w = try r3Visit()
        try DrawingPins.save(r3Form("FR-2", .confirmed), writer: w, engineerID: "ENG-0007", now: TestClock().now)
        var d = w.draft
        let std = try XCTUnwrap(d.checklist.firstIndex { $0.id == "FR-2" })
        d.checklist[std].source = .planGen
        XCTAssertTrue(PackageChecker.drawingPins(d).contains { $0.contains("office question") }, "\(PackageChecker.drawingPins(d))")
    }

    /// D-R3-2: a pin closes only what a drawing can show (form and measurement items). The picker never offers
    /// location and time, photo items or room scans; the pin sheet and the package check refuse them.
    func testFixR3_PinsOnlyCloseItemsADrawingCanShow() throws {
        let w = try r3Visit()
        let offered = Set(DrawingPins.itemChoices(w.draft).map(\.id))
        for id in ["ARR-1", "ARR-3", "RM-1", "RM-3", "UT-2", "WA-1", "DM-1"] {
            XCTAssertFalse(offered.contains(id), "\(id) must not be offered for a pin")
        }
        XCTAssertTrue(offered.contains("FR-1")); XCTAssertTrue(offered.contains("ST-2"))
        for item in w.draft.checklist where offered.contains(item.id) {
            XCTAssertTrue([.form, .measurement].contains(item.how), item.id)
        }
        XCTAssertTrue(r3Form("ARR-3", .confirmed).problems(in: w.draft).contains { $0.field == "item_id" })
        XCTAssertThrowsError(try DrawingPins.save(r3Form("UT-2", .confirmed), writer: w, engineerID: "ENG-0007"))
        XCTAssertNil(w.draft.progress["UT-2"]?.closedByPins)

        // A pin that got in anyway (a draft from before the rule) is refused by the package check.
        var d = w.draft
        try DrawingPins.save(r3Form("FR-1", .confirmed), writer: w, engineerID: "ENG-0007", now: TestClock().now)
        d = w.draft
        let i = try XCTUnwrap(d.drawingPins?.pins.firstIndex { $0.itemID == "FR-1" })
        d.drawingPins?.pins[i].itemID = "RM-1"
        XCTAssertTrue(PackageChecker.drawingPins(d).contains { $0.contains("a drawing can't show") }, "\(PackageChecker.drawingPins(d))")
        XCTAssertTrue(PinRules.canPin(try XCTUnwrap(d.checklist.first { $0.id == "FN-3" })))
        XCTAssertFalse(PinRules.canPin(try XCTUnwrap(d.checklist.first { $0.id == "ARR-2" })))
    }

    /// Journal replay: a pin's number is never given again, whatever order the changes come back in, and a place
    /// outside the page is refused by the journal itself (not only by the form).
    func testReview3_JournalKeepsTheCounterAndRefusesPlacesOffThePage() throws {
        var d = try modeDraft(.verifyDrawings, jobType: .remodel)
        func pin(_ n: Int, x: Double = 0.5, y: Double = 0.5, page: Int = 1) -> DrawingPin {
            DrawingPin(id: DrawingPin.id(number: n), number: n, drawingFileID: "FILE-TEST-1", page: page, xFrac: x, yFrac: y,
                       itemID: nil, status: nil, photoNullReason: "Nothing to see in a photo", recordedBy: "ENG-0007",
                       recordedAt: "2026-12-18T17:00:00Z", note: "Made-up note")
        }
        let changes: [VisitChange] = [.upsertPin(pin(1), drawing: r3Drawing), .upsertPin(pin(2), drawing: r3Drawing),
                                      .removePin(id: "PIN-2"), .removePin(id: "PIN-1")]
        for c in changes {
            let again = try JSONDecoder().decode(VisitChange.self, from: JSONEncoder().encode(c))
            try again.apply(to: &d)
        }
        XCTAssertEqual(d.pins, []); XCTAssertEqual(d.nextPinNumber, 3)
        // The whole draft through a snapshot.
        let back = try JSONDecoder().decode(VisitDraft.self, from: JSONEncoder().encode(d))
        XCTAssertEqual(back.nextPinNumber, 3)
        for bad in [pin(3, x: 1.00001), pin(3, y: -0.00001), pin(3, x: .nan), pin(3, x: .infinity), pin(3, page: 0)] {
            XCTAssertThrowsError(try VisitChange.upsertPin(bad, drawing: r3Drawing).apply(to: &d))
        }
        XCTAssertEqual(d.pins, []); XCTAssertEqual(d.nextPinNumber, 3, "a refused pin does not use up a number")
    }
}
