import CaptureModels
import XCTest
@testable import VisitFlow

/// D-PG-9: the forms record the plan generator facts (corners, use and ends, chimney point and serves) through the
/// normal save, kept apart from the records. Made-up data.
final class PlangenFormTests: XCTestCase {
    func saver(_ w: MemoryVisitWriter) -> FormSaver { FormSaver(writer: w, engineerID: "ENG-0007", now: { TestClock().now }) }

    func testCornerOptionsNameCompassCornersOnlyWhenClear() {
        var d = sampleDraft()                                     // 20 x 15 house, north 90 = along +y
        let ids = TapeCornerOptions.options(buildingID: "B-1", in: d).map(\.id)
        XCTAssertEqual(Array(ids.prefix(4)), ["B-1.NE", "B-1.NW", "B-1.SE", "B-1.SW"])
        XCTAssertTrue(ids.contains("W-1.start") && ids.contains("W-4.end"))
        XCTAssertEqual(ids.count, 4 + 8)
        let sw = TapeCornerOptions.options(buildingID: "B-1", in: d).first { $0.id == "B-1.SW" }
        XCTAssertEqual(sw?.label, "South-west outside corner")
        // Turned 45 degrees: corners point due N/S/E/W, so no compass names; north unknown: none either.
        d.floorplan.buildings[0].values.northAngleDeg = 45
        XCTAssertFalse(TapeCornerOptions.options(buildingID: "B-1", in: d).contains { $0.id.hasPrefix("B-1.") })
        d.floorplan.buildings[0].values.northAngleDeg = nil
        XCTAssertFalse(TapeCornerOptions.options(buildingID: "B-1", in: d).contains { $0.id.hasPrefix("B-1.") })
        // North along +x (0): the corner at x max, y max is north-west.
        d.floorplan.buildings[0].values.northAngleDeg = 0
        XCTAssertEqual(TapeCornerOptions.compassCorners(d.floorplan.walls, northDeg: 0), ["NE", "NW", "SE", "SW"])
        XCTAssertNil(TapeCornerOptions.options(buildingID: nil, in: d).first)
    }

    func testTapeCheckSavesCornersAndFillsTheWords() throws {
        let w = MemoryVisitWriter(sampleDraft())
        var m = MeasurementForm(kind: .tapeCheck, buildingID: "B-1")
        let opts = TapeCornerOptions.options(buildingID: "B-1", in: w.draft)
        m.pickCorner(opts.first { $0.id == "B-1.SW" }, from: true)
        m.to = "Corner by the gate"
        m.pickCorner(opts.first { $0.id == "W-1.end" }, from: false)
        XCTAssertEqual(m.from, "South-west outside corner", "empty words are filled from the corner")
        XCTAssertEqual(m.to, "Corner by the gate", "typed words are kept")
        m.lengthFt.value = 20; m.planLengthFt.value = 20
        let id = try saver(w).save(m).id
        XCTAssertEqual(w.draft.plangen?.tapeChecks[id], TapeCorners(from: "B-1.SW", to: "W-1.end"))
        // Opened again: the corners come back; clearing one and saving only changes the facts.
        var again = MeasurementForm(editing: w.draft.measurements.measurements.first { $0.id == id }!).withPlangen(w.draft)
        XCTAssertEqual(again.fromCorner, "B-1.SW")
        again.pickCorner(nil, from: false)
        XCTAssertEqual(try saver(w).save(again), .saved(id: id))
        XCTAssertEqual(w.draft.plangen?.tapeChecks[id], TapeCorners(from: "B-1.SW", to: nil))
        XCTAssertEqual(try saver(w).save(again.withPlangen(w.draft)), .unchanged(id: id), "nothing changed")
        // A height has no corners.
        var h = MeasurementForm(kind: .height); h.from = "Floor"; h.to = "Ceiling"; h.lengthFt.value = 8
        h.fromCorner = "B-1.SW"
        XCTAssertEqual(h.plangenChanges(id: "M-9"), [])
    }

    func testMemberUseDefaultsAndEnds() throws {
        let w = MemoryVisitWriter(sampleDraft())
        let rafter = MemberForm(type: .rafter, floorID: .first).withPlangen(w.draft)
        XCTAssertEqual(rafter.use, .roof, "a new rafter starts as roof")
        XCTAssertNil(MemberForm(type: .beam, floorID: .first).withPlangen(w.draft).use, "a beam's use is asked")
        XCTAssertFalse(rafter.hasEnds)

        var beam = MemberForm(type: .beam, floorID: .first).withPlangen(w.draft)
        beam.location = "Made-up beam over the opening"; beam.setNominal("4x10"); beam.spanFt.value = 10
        beam.direction.value = .x; beam.condition.value = .good
        beam.use = .floor
        let opts = MemberForm.endOptions(floor: .first, in: w.draft)
        XCTAssertEqual(opts.map(\.id), ["W-1", "W-2", "W-3", "W-4"])
        beam.startEnd = .element("W-2"); beam.endEnd = .notSeen
        let id = try saver(w).save(beam).id
        XCTAssertEqual(w.draft.plangen?.members[id], MemberPlanInfo(use: .floor, ends: MemberEnds(start: "W-2", end: nil)))
        let back = MemberForm(editing: w.draft.structure.members.first { $0.id == id }!).withPlangen(w.draft)
        XCTAssertEqual(back.startEnd, .element("W-2"))
        XCTAssertEqual(back.endEnd, .notSeen)
        XCTAssertEqual(back.use, .floor)
        // In the package file.
        XCTAssertEqual(w.draft.plangenFieldsFile?.members.first?.ends, MemberEnds(start: "W-2", end: nil))
    }

    func testChimneyPointAndServesPickList() throws {
        let w = MemoryVisitWriter(sampleDraft())
        var ch = ChimneyForm(wallID: "W-4").withPlangen(w.draft, buildingID: "B-1")
        XCTAssertEqual(ch.planBuildingID, "B-1")
        XCTAssertEqual(ChimneyForm.planFloor(buildingID: "B-1", in: w.draft), .first)
        ch.material.value = .brick; ch.planWidthFt.value = 2; ch.planDepthFt.value = 3
        ch.heightAboveRoofFt.value = 3; ch.condition.value = .fair
        ch.setServes(.fireplaceInUse)
        ch.reinforced = .cantCheck(ChimneyForm.reinforcingHidden); ch.anchored.value = false
        ch.position.value = .exteriorWall; ch.stories.value = 1; ch.affectedByWork.value = false
        for k in [\ChimneyForm.footingWidthIn, \.footingLengthIn, \.footingDepthIn] {
            ch[keyPath: k] = .cantCheck(ChimneyForm.footingHidden)
        }
        ch.planPoint = PlanPoint(xFt: -1, yFt: 7.5)
        let id = try saver(w).save(ch).id
        XCTAssertEqual(w.draft.structure.chimneys.first?.values.serves, "fireplace_in_use")
        XCTAssertEqual(w.draft.plangen?.chimneys[id], ChimneyPlanPoint(buildingID: "B-1", planPoint: PlanPoint(xFt: -1, yFt: 7.5)))
        XCTAssertEqual(ch.servesKind, .fireplaceInUse)

        // An older chimney with free words: shown, and kept in the note when a pick replaces them.
        var old = ChimneyForm(editing: w.draft.structure.chimneys[0])
        old.serves = FieldInput("Furnace flue")
        XCTAssertEqual(old.servesOldWords, "Furnace flue")
        XCTAssertNil(old.servesKind)
        old.setServes(.appliance)
        XCTAssertEqual(old.serves.value, "appliance")
        XCTAssertTrue(old.evidence.note.contains("Furnace flue"))
    }

    func testServesWordsAreReadLikeTheExport() {
        let cases: [(String, ChimneyServes)] = [
            ("fireplace_in_use", .fireplaceInUse), ("Living room fireplace", .fireplaceInUse),
            ("Furnace flue", .appliance), ("Not in use", .abandoned), ("Abandoned fireplace", .abandoned),
            ("Fireplace and the furnace", .unknown), ("Kitchen", .unknown)]
        for (words, want) in cases { XCTAssertEqual(ChimneyServes.from(words: words), want, words) }
    }

    func testOriginHintOnlyWhenADrawingExists() throws {
        XCTAssertFalse(BuildingForm.showsDrawingHint(sampleDraft()))
        var d = sampleDraft()
        d.visitMode = .verifyDrawings
        XCTAssertTrue(BuildingForm.showsDrawingHint(d))
        XCTAssertTrue(BuildingForm.drawingHint.contains("left to right"))
    }
}
