import Foundation
import XCTest
@testable import CaptureModels

/// Drawing pins (round 3, Part C): the Swift models read and write the made-up sample exactly, and the journal
/// change keeps the rules that must hold whoever sends it.
final class DrawingPinModelTests: XCTestCase {
    let pinnedPackage = repoRoot.appendingPathComponent("samples/packages/0000000001/V20270105-D7W3K9PB")

    func testNamesAreTheContractValues() {
        XCTAssertEqual(PinStatus.allCases.map(\.rawValue), ["confirmed", "different", "cant_verify"])
        XCTAssertEqual(PinStatus.allCases.map(\.label), ["As drawn", "Different", "Can't verify"])
        XCTAssertEqual(PackageFormat.drawingPins, "drawing_pins.json")
        XCTAssertEqual(PackageFormat.contentType(forPath: PackageFormat.drawingPins), "application/json")
        XCTAssertEqual(DrawingPin.id(number: 12), "PIN-12")
        XCTAssertTrue(DrawingPin.isPinID("PIN-3")); XCTAssertFalse(DrawingPin.isPinID("IMG_003"))
    }

    func testPinnedSampleRoundTrips() throws {
        try assertRoundTrip(DrawingPinsFile.self, pinnedPackage.appendingPathComponent("drawing_pins.json"))
        try assertRoundTrip(ChecklistFile.self, pinnedPackage.appendingPathComponent("checklist.json"))
        try assertRoundTrip(Manifest.self, pinnedPackage.appendingPathComponent("manifest.json"))
        let file = try JSONDecoder().decode(DrawingPinsFile.self,
                                            from: Data(contentsOf: pinnedPackage.appendingPathComponent("drawing_pins.json")))
        XCTAssertEqual(file.pins.map(\.number), [1, 2, 3, 5, 6, 7, 8])
        XCTAssertEqual(file.pins.map(\.status), [.confirmed, .different, .cantVerify, .confirmed, .confirmed, .confirmed, nil])
        XCTAssertEqual(file.pins[1].values, ["anchor_bolt_spacing_in": .number(48)])
        XCTAssertEqual(file.pins[2].photoNullReason, "Closet locked: nothing to photograph")
        XCTAssertNil(file.pins[6].itemID)
        XCTAssertEqual(file.drawings.map(\.kind), [.pdf, .image])
        XCTAssertEqual(file.drawings[1].nullFields, ["bytes", "updated_at"])
        XCTAssertTrue(file.pins.allSatisfy(\.isOnPage))
        let cl = try JSONDecoder().decode(ChecklistFile.self, from: Data(contentsOf: pinnedPackage.appendingPathComponent("checklist.json")))
        XCTAssertEqual(cl.items.first { $0.id == "FL-1" }?.closedByPins, ["PIN-1"])
        XCTAssertNil(cl.items.first { $0.id == "FN-3" }?.closedByPins)
        // The older samples have neither the field nor the file, and still round-trip (PackageRoundTripTests).
        let old = try JSONDecoder().decode(ChecklistFile.self, from: Data(contentsOf: samplePackage.appendingPathComponent("checklist.json")))
        XCTAssertTrue(old.items.allSatisfy { $0.closedByPins == nil })
        XCTAssertFalse(String(decoding: try PackageJSON.encode(old), as: UTF8.self).contains("closed_by_pins"))
    }

    func testTheJournalKeepsPinsOnThePageAndNumbersUnused() throws {
        var d = VisitDraft(visitID: "V20261218-K7Q2M9XA",
                           project: ProjectRef(projectNumber: "0000000001", address: "100 Example Street (made up)", jobType: .remodel),
                           engineer: EngineerRef(engineerID: "ENG-0007", name: "Sample Engineer (fictional)"),
                           startedAt: "2026-12-18T17:00:00Z",
                           device: Manifest.Device(model: "iPad (test)", osVersion: "18.0", appVersion: "0.1.0", appBuild: "1"),
                           standinsActive: [], checklist: [], standardListVersion: "0.1-draft",
                           fable: .init(status: .standin, schemaVersion: nil), questions: nil)
        let drawing = PinnedDrawing(fileID: "FILE-TEST-1", kind: .pdf, pages: 2, bytes: 10, updatedAt: nil,
                                    nullReasons: ["updated_at": "Not recorded when the drawing was downloaded"])
        func pin(_ n: Int, x: Double = 0.5, y: Double = 0.5, page: Int = 1, file: String = "FILE-TEST-1") -> DrawingPin {
            DrawingPin(id: DrawingPin.id(number: n), number: n, drawingFileID: file, page: page, xFrac: x, yFrac: y,
                       itemID: nil, status: nil, photos: ["IMG_001"], recordedBy: "ENG-0007",
                       recordedAt: "2026-12-18T17:05:00Z", note: "A made-up note")
        }
        XCTAssertNil(d.drawingPins); XCTAssertEqual(d.pins, []); XCTAssertEqual(d.nextPinNumber, 1)
        for bad in [pin(1, x: -0.001), pin(1, x: 1.001), pin(1, y: 2), pin(1, page: 0), pin(1, file: "FILE-OTHER")] {
            XCTAssertThrowsError(try VisitChange.upsertPin(bad, drawing: drawing).apply(to: &d)) {
                XCTAssertEqual($0 as? VisitChangeError, .pinOutsidePage)
            }
        }
        XCTAssertNil(d.drawingPins, "nothing was written")
        // The corners are on the page.
        try VisitChange.upsertPin(pin(1, x: 0, y: 0), drawing: drawing).apply(to: &d)
        try VisitChange.upsertPin(pin(2, x: 1, y: 1, page: 2), drawing: drawing).apply(to: &d)
        XCTAssertEqual(d.nextPinNumber, 3)
        try VisitChange.removePin(id: "PIN-2").apply(to: &d)
        XCTAssertEqual(d.pins.map(\.id), ["PIN-1"]); XCTAssertEqual(d.nextPinNumber, 3, "2 is never given again")
        // The same pin again replaces it; the drawing's entry is kept once.
        var moved = pin(1, x: 0.25, y: 0.75); moved.note = "Changed"
        try VisitChange.upsertPin(moved, drawing: drawing).apply(to: &d)
        XCTAssertEqual(d.pins, [moved]); XCTAssertEqual(d.drawingPins?.drawings, [drawing])
        XCTAssertEqual(d.drawingPinsFile?.pins, [moved]); XCTAssertEqual(d.drawingPinsFile?.visitID, d.visitID)
        // A deleted photo is taken off its pins too.
        d.photos = [PhotoMeta(id: "IMG_001", takenAt: "2026-12-18T17:01:00Z", takenBy: "ENG-0007", roomID: nil,
                              checklistItemIDs: [], elementIDs: [], wallID: nil, gps: nil, pose: nil, widthPx: 1,
                              heightPx: 1, nullReasons: ["gps": "No fix", "pose": "Not in a scan"])]
        try VisitChange.removePhoto(id: "IMG_001").apply(to: &d)
        XCTAssertEqual(d.pins[0].photos, [])
        // A finished visit takes no pin change.
        try VisitChange.seal(endedAt: "2026-12-18T18:00:00Z").apply(to: &d)
        XCTAssertThrowsError(try VisitChange.removePin(id: "PIN-1").apply(to: &d)) { XCTAssertEqual($0 as? VisitChangeError, .visitSealed) }
        XCTAssertThrowsError(try VisitChange.upsertPin(pin(3), drawing: drawing).apply(to: &d))
        // Only drawings that still carry a pin are listed in the file; with no pin there is no file.
        var none = d; none.drawingPins?.pins = []
        XCTAssertNil(none.drawingPinsFile)
    }
}
