import CaptureModels
import Foundation
import XCTest
@testable import VisitFlow

/// UX-S11: nothing on screen shows an internal ID or a raw value.
final class DisplayNamesTests: XCTestCase {
    func kitchenDraft() -> VisitDraft {
        var d = sampleDraft()
        let ev = Evidence(method: .scan, recordedBy: "ENG-0007", recordedAt: "2026-12-18T17:10:00Z",
                          nullReasons: ["ceiling_height_ft": "Not measured yet"])
        d.floorplan.rooms.append(Record(id: "R-1", values: RoomValues(name: "Kitchen", floorID: .first, scanFile: nil,
                                                                      wallIDs: ["W-1", "W-2", "W-3", "W-4"],
                                                                      ceilingHeightFt: nil), evidence: ev))
        return d
    }

    func testWallsByRoomAndCompassWhenNorthIsKnown() {
        let d = kitchenDraft()   // north angle 90: north is +y
        XCTAssertEqual(DisplayNames.wall("W-1", in: d), "Kitchen – south wall, 20' 0\"")
        XCTAssertEqual(DisplayNames.wall("W-2", in: d), "Kitchen – east wall, 15' 0\"")
        XCTAssertEqual(DisplayNames.wall("W-3", in: d), "Kitchen – north wall, 20' 0\"")
        XCTAssertEqual(DisplayNames.wall("W-4", in: d), "Kitchen – west wall, 15' 0\"")
    }

    func testWallsWithoutNorthAreNumberedInTheirRoom() {
        var d = kitchenDraft()
        d.floorplan.buildings[0].values.northAngleDeg = nil
        XCTAssertEqual(DisplayNames.wall("W-2", in: d), "Kitchen – wall 2, 15' 0\"")
    }

    func testSharedAndLooseWalls() {
        var d = kitchenDraft()
        var dining = d.floorplan.rooms[0]
        dining.id = "R-2"; dining.values.name = "Dining room"; dining.values.wallIDs = ["W-2"]
        d.floorplan.rooms.append(dining)
        XCTAssertEqual(DisplayNames.wall("W-2", in: d), "Wall between Kitchen and Dining room, 15' 0\"")
        d.floorplan.rooms.removeAll()
        XCTAssertEqual(DisplayNames.wall("W-3", in: d), "Outside wall 3, 20' 0\"")
        XCTAssertEqual(DisplayNames.wall("W-99", in: d), "A wall no longer on the plan")
    }

    func testPhotosNotesAndElements() throws {
        var d = kitchenDraft()
        d.notes.append(NoteMeta(id: "NOTE_002", recordedAt: "2026-12-18T17:10:00Z", recordedBy: "ENG-0007",
                                durationS: 12.4, roomID: nil, photoID: nil, checklistItemID: nil, transcript: nil,
                                locale: "en-US", nullReasons: [:]))
        XCTAssertEqual(DisplayNames.photo("IMG_004"), "Photo 4")
        XCTAssertEqual(DisplayNames.note("NOTE_002", in: d), "Voice note 2 (0:12)")
        XCTAssertEqual(DisplayNames.element("B-1", in: d), "Main house")
        XCTAssertEqual(DisplayNames.element("R-1", in: d), "Kitchen")
        XCTAssertEqual(DisplayNames.element("nope", in: d), "an item no longer in this visit")
        var f = FoundationForm()
        f.setType(.crawlspace); f.location = "under the north wall"
        XCTAssertEqual(f.type.value, .crawlspace)
    }

    func testRawValuesHaveLabels() {
        XCTAssertEqual(RoofingMaterial.asphaltShingle.label, "Asphalt shingle")
        XCTAssertEqual(SheathingMaterial.osb.label, "OSB")
        XCTAssertEqual(ChimneyMaterial.metalFlue.label, "Metal flue")
        XCTAssertEqual(HardwareKind.holddown.label, "Hold-down")
        XCTAssertEqual(PropertyLineSide.rear.label, "Back")
        XCTAssertEqual(DisplayNames.source(.planGen), "Office questions")
        XCTAssertEqual(DisplayNames.source(.fable), "Extra checklist items")
        XCTAssertEqual(DisplayNames.section("Plan gen questions"), "Office questions")
        XCTAssertEqual(DisplayNames.field("north_angle_deg"), "North angle")
        XCTAssertEqual(DisplayNames.field("some_new_field_ft"), "Some new field")
        XCTAssertEqual(Direction.degrees(45).label, "45° from x")
        for s in [ChecklistFile.FableStatus.failed, .standin] {
            XCTAssertFalse(DisplayNames.extraItemsMissing(s)!.contains("Fable"))
        }
    }

    func testMessagesLoseIDsAndFieldNames() {
        let d = kitchenDraft()
        XCTAssertEqual(DisplayNames.clean("B-1: 'north_angle_deg' is null without a reason", in: d),
                       "Main house: North angle has no value and no reason: enter it, or tap \"Can't check\" and say why")
        XCTAssertEqual(DisplayNames.clean("Wall W-3 is marked to be removed", in: d),
                       "Wall Kitchen – north wall, 20' 0\" is marked to be removed")
        XCTAssertEqual(DisplayNames.clean("FN-3 is missing", in: d), "\"Anchor bolts: diameter, spacing, edge distance\" is missing")
        XCTAssertEqual(DisplayNames.clean("Nothing to clean", in: d), "Nothing to clean")
        XCTAssertFalse(DisplayNames.clean(ErrorCode.fableFailed.userMessage, in: d).contains("Fable"))
        XCTAssertEqual(DisplayNames.clean("Your answer differs from what plan gen assumed", in: d),
                       "Your answer differs from what the office assumed")
        XCTAssertFalse(DisplayNames.clean("R-1 and IMG_004", in: d).contains("R-1"))
    }
}
