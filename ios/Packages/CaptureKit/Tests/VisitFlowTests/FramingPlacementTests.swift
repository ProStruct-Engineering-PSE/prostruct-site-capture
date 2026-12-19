import CaptureModels
import FloorPlan
import Foundation
import XCTest
@testable import VisitFlow

/// Framing on the plan, as the screen uses it: placing, direction, bearing walls, the sketch, deleting, the card
/// and the review lines.
final class FramingPlacementTests: XCTestCase {
    var writer: MemoryVisitWriter!
    var saver: FormSaver!
    var sink: MemoryEventSink!
    let later = Timestamps.date("2026-12-18T17:51:00Z")!

    func pt(_ x: Double, _ y: Double) -> PlanPoint { PlanPoint(xFt: x, yFt: y) }
    var d: VisitDraft { writer.draft }
    func run(_ id: String) -> Record<FramingRunValues>? { d.runs.first { $0.id == id } }
    func member(_ id: String) -> Record<MemberValues> { d.structure.members.first { $0.id == id }! }

    /// The first sample's visit with nothing placed yet.
    func start(_ edit: (inout VisitDraft) -> Void = { _ in }) throws {
        var draft = try flowSampleDraft()
        draft.framingRuns = nil; draft.sketchRooms = nil
        edit(&draft)
        writer = MemoryVisitWriter(draft)
        saver = FormSaver(writer: writer, engineerID: "ENG-0007", now: { self.later })
        sink = MemoryEventSink()
        CaptureEvents.sink = sink
    }

    /// The same members with no scan at all (a structure-only visit).
    func startUnscanned() throws {
        try start { d in
            d.floorplan.walls = []; d.floorplan.rooms = []; d.floorplan.openings = []; d.floorplan.wallTypes = []
            d.scannedRooms = []
            for i in d.structure.members.indices { d.structure.members[i].values.roomID = nil }
        }
    }

    override func tearDown() { CaptureEvents.sink = nil }

    func message(_ body: () throws -> Void) -> String? {
        do { try body(); return nil } catch let e as FormErrors { return e.problems.first?.message } catch { return "\(error)" }
    }

    // MARK: placing

    func testTapARoomCopiesItsOutlineAndLinksTheMember() throws {
        try start()
        let before = d.structure.members
        let id = try FramingPlacement.place(memberID: "J-1", buildingID: "B-1", floor: .first, at: .room("R-1"), saver: saver)
        XCTAssertEqual(id, "FP-1")
        let r = try XCTUnwrap(run(id))
        XCTAssertEqual(r.values.kind, .joists); XCTAssertEqual(r.values.shape, .area)
        XCTAssertEqual(r.values.memberID, "J-1"); XCTAssertEqual(r.values.roomID, "R-1")
        XCTAssertEqual(r.values.frame, .floorplan); XCTAssertEqual(r.evidence.method, .seen)
        XCTAssertTrue(FramingGeometry.sameOutline(r.values.points ?? [], [pt(0, 0), pt(12.5, 0), pt(12.5, 30), pt(0, 30)]))
        XCTAssertEqual(r.evidence.recordedBy, "ENG-0007"); XCTAssertEqual(r.evidence.recordedAt, "2026-12-18T17:51:00Z")
        // Nothing entered twice: the member record is untouched, and the run has no size of its own.
        XCTAssertEqual(d.structure.members, before)
        XCTAssertEqual(FramingRules.problems(d), [])
        // The same joists over a second room: a second run of the same member.
        XCTAssertEqual(try FramingPlacement.place(memberID: "J-1", buildingID: "B-1", floor: .first, at: .room("R-2"), saver: saver), "FP-2")
        XCTAssertEqual(d.runs.map(\.values.memberID), ["J-1", "J-1"])
    }

    /// D-R3-3: a post flagged after a rescan shows why on its sheet, and "Keep it where it is" clears it.
    func testFixR3_KeepAFlaggedPostWhereItIs() throws {
        try start()
        let post = try FramingPlacement.place(memberID: "P-1", buildingID: "B-1", floor: .first, at: .point(pt(12, 14)), saver: saver)
        var state = try CaptureState.load(from: d)
        state.framingRecheck[post] = [pt(12, 14)]
        try writer.apply(try state.change())
        XCTAssertEqual(FramingPlacement.detail(run: try XCTUnwrap(run(post)), in: d), FramingPlanChecks.planChanged)
        XCTAssertEqual(FramingPlacement.card(d).status, .partly("1 to check: the plan changed"))
        try FramingPlacement.keepWhereItIs(runID: post, writer: writer)
        XCTAssertEqual(FramingPlanChecks.toCheck(d).count, 0)
        XCTAssertEqual(run(post)?.values.points, [pt(12, 14)], "kept exactly where it was")
    }

    func testDragLinePointAndRectangleAreStoredWhereDrawn() throws {
        try start()
        let line = try FramingPlacement.place(memberID: "H-1", buildingID: "B-1", floor: .first,
                                              at: .line(pt(25.004, 0.1), pt(30.2, 0.149)), saver: saver)
        XCTAssertEqual(run(line)?.values.points, [pt(25, 0.1), pt(30.2, 0.15)], "exactly where drawn, rounded to 0.01 ft; no snapping")
        XCTAssertEqual(run(line)?.values.kind, .header)
        let post = try FramingPlacement.place(memberID: "P-1", buildingID: "B-1", floor: .first, at: .point(pt(12.31, 14.87)), saver: saver)
        XCTAssertEqual(run(post)?.values.points, [pt(12.31, 14.87)])
        let area = try FramingPlacement.place(memberID: "RF-1", buildingID: "B-1", floor: .second,
                                              at: .rectangle(pt(40, 30), pt(0, 0)), saver: saver)
        XCTAssertEqual(run(area)?.values.points, [pt(0, 0), pt(40, 0), pt(40, 30), pt(0, 30)])
        XCTAssertNil(run(area)?.values.roomID, "a dragged area is not tied to a room")
        XCTAssertEqual(FramingRules.problems(d), [])
        XCTAssertEqual(sink.events.map(\.event), [.captureFramingPlaced, .captureFramingPlaced, .captureFramingPlaced])
        XCTAssertEqual(sink.events[0].fields, ["visit_id": d.visitID, "run_id": "FP-1", "kind": "header", "frame": "floorplan", "placed": "yes"],
                       "IDs and words only: no positions in the log")
    }

    func testWrongShapeAndBadInputAreRefusedInPlainWords() throws {
        try start()
        XCTAssertEqual(message { try FramingPlacement.place(memberID: "H-1", buildingID: "B-1", floor: .first, at: .room("R-1"), saver: saver) },
                       "Header: place it as a line (drag from one end to the other).")
        XCTAssertEqual(message { try FramingPlacement.place(memberID: "J-1", buildingID: "B-1", floor: .first, at: .point(pt(1, 1)), saver: saver) },
                       "Floor joist: place it as an area (tap a room or drag across it).")
        XCTAssertEqual(message { try FramingPlacement.place(memberID: "H-1", buildingID: "B-1", floor: .first, at: .line(pt(1, 1), pt(1.1, 1)), saver: saver) },
                       "The two ends are in the same place. Drag a longer line.")
        XCTAssertEqual(message { try FramingPlacement.place(memberID: "J-1", buildingID: "B-1", floor: .first, at: .room("R-3"), saver: saver) },
                       "That room is not on this floor's plan.")
        XCTAssertEqual(message { try FramingPlacement.place(memberID: "J-9", buildingID: "B-1", floor: .first, at: .room("R-1"), saver: saver) },
                       "This member is no longer in the visit.")
        XCTAssertEqual(message { try FramingPlacement.place(memberID: "P-1", buildingID: "B-1", floor: .first, at: .unknown(reason: " ? "), saver: saver) },
                       "Say why (at least 3 letters).")
        XCTAssertEqual(d.runs, [])
    }

    func testRoomWhoseWallsDoNotCloseAsksForADrag() throws {
        try start { d in d.floorplan.rooms[0].values.wallIDs = ["W-1", "W-3", "W-4"] }
        XCTAssertEqual(message { try FramingPlacement.place(memberID: "J-1", buildingID: "B-1", floor: .first, at: .room("R-1"), saver: saver) },
                       "This room's walls don't close on the plan. Drag across the area instead.")
    }

    func testPositionUnknownIsARunWithAReasonAndIsReplacedByARealPlacement() throws {
        try start()
        let id = try FramingPlacement.place(memberID: "RF-1", buildingID: "B-1", floor: .second,
                                            at: .unknown(reason: FramingPlacement.unknownReasons[0]), saver: saver)
        var r = try XCTUnwrap(run(id))
        XCTAssertNil(r.values.points); XCTAssertNil(r.evidence.method)
        XCTAssertEqual(r.evidence.nullReasons, ["points": "Can't tell where it bears"])
        XCTAssertEqual(r.values.shape, .area)
        XCTAssertEqual(FramingRules.problems(d), [])
        XCTAssertEqual(FramingPlacement.detail(run: r, in: d), "Position unknown: Can't tell where it bears")
        // Found after all: the same run gets the position; there is never a known and an unknown run side by side.
        XCTAssertEqual(try FramingPlacement.place(memberID: "RF-1", buildingID: "B-1", floor: .second, at: .room("R-3"), saver: saver), id)
        r = try XCTUnwrap(run(id))
        XCTAssertNotNil(r.values.points); XCTAssertEqual(r.evidence.nullReasons, [:]); XCTAssertEqual(d.runs.count, 1)
        XCTAssertEqual(message { try FramingPlacement.place(memberID: "RF-1", buildingID: "B-1", floor: .second,
                                                            at: .unknown(reason: "Hidden by finishes"), saver: saver) },
                       "This is already placed on the plan. Delete that placement first.")
    }

    func testMarkTheRestNotPlacedOnlyWhenAsked() throws {
        try start()
        try FramingPlacement.place(memberID: "J-1", buildingID: "B-1", floor: .first, at: .room("R-1"), saver: saver)
        XCTAssertEqual(d.runs.count, 1, "members without a run simply have no run")
        XCTAssertEqual(try FramingPlacement.markRestNotPlaced(buildingID: "B-1", saver: saver), 4)
        XCTAssertEqual(d.runs.filter { $0.values.points == nil }.map(\.values.memberID), ["CJ-1", "RF-1", "H-1", "P-1"])
        XCTAssertEqual(Set(d.runs.compactMap { $0.evidence.nullReasons["points"] }), ["Not placed on the plan"])
        XCTAssertEqual(d.runs.first { $0.values.memberID == "H-1" }?.values.floorID, .first, "filed under the member's own floor")
        XCTAssertEqual(FramingRules.problems(d), [])
        XCTAssertEqual(try FramingPlacement.markRestNotPlaced(buildingID: "B-1", saver: saver), 0)
    }

    // MARK: direction lives on the member

    func testDirectionSetOnThePlanIsWrittenToTheMemberOnly() throws {
        try start { d in
            let i = d.structure.members.firstIndex { $0.id == "J-1" }!
            d.structure.members[i].values.direction = nil
            d.structure.members[i].evidence.nullReasons["direction"] = "Covered by the ceiling"
            d.structure.members[i].evidence.carriedFromVisit = "V20261201-AAAAAAAA"
        }
        let id = try FramingPlacement.place(memberID: "J-1", buildingID: "B-1", floor: .first, at: .room("R-1"), saver: saver)
        XCTAssertEqual(FramingPlacement.detail(run: run(id)!, in: d), "Which way it runs is not set")
        let tapped = try XCTUnwrap(FramingGeometry.direction(from: pt(2, 5), to: pt(2.3, 20)))
        try FramingPlacement.setDirection(memberID: "J-1", to: tapped.direction, saver: saver)
        let m = member("J-1")
        XCTAssertEqual(m.values.direction, .y)
        XCTAssertNil(m.evidence.nullReasons["direction"])
        XCTAssertEqual(m.evidence.recordedAt, "2026-12-18T17:51:00Z"); XCTAssertNil(m.evidence.carriedFromVisit, "changed now, so it is this visit's")
        XCTAssertEqual(m.values.nominal, "2x8"); XCTAssertEqual(m.values.spacingIn, 16)
        XCTAssertEqual(m.evidenceProblems(), [])
        // The run has no direction field at all.
        guard case .object(let o)? = try? PackageJSON.tree(run(id)!) else { return XCTFail() }
        XCTAssertNil(o["direction"])
        XCTAssertEqual(FramingPlacement.detail(run: run(id)!, in: d), "Runs up and down on the plan")
        XCTAssertEqual(FramingDrawing.marks(buildingID: "B-1", floor: .first, in: d)[0].arrow?.map(\.xFt), [6.25, 6.25])
    }

    func testSameDirectionWritesNothingSoACarriedValueKeepsItsOrigin() throws {
        try start()
        let before = member("J-1")
        let n = writer.applied.count
        try FramingPlacement.setDirection(memberID: "J-1", to: .x, saver: saver)
        XCTAssertEqual(writer.applied.count, n)
        XCTAssertEqual(member("J-1"), before)
        XCTAssertEqual(message { try FramingPlacement.setDirection(memberID: "P-1", to: .x, saver: saver) },
                       "A post stands upright: it has no direction on the plan.")
    }

    func testDirectionOnAMemberWithNoMethodYetGetsSeen() throws {
        try start { d in
            let i = d.structure.members.firstIndex { $0.id == "H-1" }!
            d.structure.members[i].evidence.method = nil
            d.structure.members[i].values = MemberValues(type: .header, floorID: .first, location: "Over the window")
            d.structure.members[i].evidence.methodByField = [:]
            d.structure.members[i].evidence.nullReasons = Dictionary(uniqueKeysWithValues: MemberValues.valueFields.map { ($0, "Covered by drywall") })
        }
        try FramingPlacement.setDirection(memberID: "H-1", to: .degrees(30), saver: saver)
        XCTAssertEqual(member("H-1").evidence.method, .seen)
        XCTAssertEqual(member("H-1").evidenceProblems(), [])
    }

    // MARK: bearing walls

    func testConfirmedBearingGoesThroughTheWallAndAddsARunWithNoGeometry() throws {
        try start()
        XCTAssertNil(d.floorplan.walls.first { $0.id == "W-2" }!.values.bearing)
        let id = try FramingPlacement.confirmBearing(wallID: "W-2", saver: saver)
        let wall = d.floorplan.walls.first { $0.id == "W-2" }!
        XCTAssertEqual(wall.values.bearing, true); XCTAssertNil(wall.evidence.nullReasons["bearing"])
        let r = try XCTUnwrap(run(id))
        XCTAssertEqual(r.values.kind, .bearingWall); XCTAssertEqual(r.values.wallID, "W-2"); XCTAssertNil(r.values.memberID)
        XCTAssertNil(r.values.points); XCTAssertEqual(r.evidence.nullReasons, [:]); XCTAssertNil(r.evidence.method)
        XCTAssertEqual(r.values.floorID, .first)
        XCTAssertEqual(FramingRules.problems(d), [])
        XCTAssertEqual(FramingPlacement.title(run: r, in: d).hasPrefix("Bearing wall: "), true)
        // Tapping it again changes nothing.
        XCTAssertEqual(try FramingPlacement.confirmBearing(wallID: "W-2", saver: saver), id)
        XCTAssertEqual(d.runs.count, 1)
        XCTAssertEqual(FramingPlacement.confirmBearingTitle, "Confirmed bearing on site")
    }

    func testWallAlreadyMarkedBearingJustGetsItsRun() throws {
        try start()
        let before = d.floorplan.walls.first { $0.id == "W-5" }!
        XCTAssertEqual(before.values.bearing, true)
        let id = try FramingPlacement.confirmBearing(wallID: "W-5", saver: saver)
        XCTAssertEqual(run(id)?.values.wallID, "W-5")
        XCTAssertEqual(d.floorplan.walls.first { $0.id == "W-5" }!, before, "the wall record is not rewritten")
    }

    func testWallFormKeepsThePlanInStep() throws {
        try start()
        // Marked in the wall's own form: it shows on the framing plan without a second tap.
        var form = WallForm(editing: d.floorplan.walls.first { $0.id == "W-3" }!, wallTypes: d.floorplan.wallTypes)
        form.bearing = .confirmedBearing
        try saver.save(form)
        XCTAssertEqual(d.runs.map(\.values.wallID), ["W-3"])
        // Unmarked again: the run goes too, so the package never names a wall that is not bearing.
        form = WallForm(editing: d.floorplan.walls.first { $0.id == "W-3" }!, wallTypes: d.floorplan.wallTypes)
        form.bearing = .notConfirmed(reason: "Could not see what sits on it")
        try saver.save(form)
        XCTAssertEqual(d.runs, [])
        // The run goes with the wall change itself (one journaled change), so only the placing is logged.
        XCTAssertEqual(sink.events.map(\.event).filter { $0 == .captureFramingPlaced || $0 == .captureFramingRemoved },
                       [.captureFramingPlaced])
    }

    /// Review 3: a wall marked bearing before framing could be placed (an older visit, a correction of an older
    /// package, or a crash between the wall change and its run) has no run. The plan must still offer to put it on.
    func testReview3_BearingWallWithoutARunIsStillOfferedOnThePlan() throws {
        try start()
        XCTAssertEqual(d.floorplan.walls.first { $0.id == "W-5" }!.values.bearing, true)
        XCTAssertEqual(d.runs, [])
        var o = FramingPlacement.options(at: pt(12.6, 10), buildingID: "B-1", floor: .first, in: d)
        XCTAssertEqual(o.wallID, "W-5"); XCTAssertEqual(o.existing, [])
        XCTAssertTrue(FramingPlacement.kinds(forDrag: false, options: o).contains(.bearingWall),
                      "a bearing wall with no run must be offered, or it can never get on the framing plan")
        let id = try FramingPlacement.confirmBearing(wallID: "W-5", saver: saver)
        o = FramingPlacement.options(at: pt(12.6, 10), buildingID: "B-1", floor: .first, in: d)
        XCTAssertEqual(o.existing, [id])
        XCTAssertFalse(FramingPlacement.kinds(forDrag: false, options: o).contains(.bearingWall))
    }

    // MARK: deleting

    func testDeletingAMemberRemovesItsRuns() throws {
        try start()
        try FramingPlacement.place(memberID: "P-1", buildingID: "B-1", floor: .first, at: .point(pt(12.5, 15)), saver: saver)
        try FramingPlacement.place(memberID: "H-1", buildingID: "B-1", floor: .first, at: .line(pt(25, 0), pt(30, 0)), saver: saver)
        // PS-2's location text names P-1 but nothing blocks deleting the post record itself.
        try writer.apply(.setItemProgress(itemID: "FR-3", progress: ItemProgress(status: .done, captures: ["H-1", "P-1"])))
        try Removal.remove("P-1", writer: writer)
        XCTAssertEqual(d.runs.map(\.values.memberID), ["H-1"])
        XCTAssertEqual(FramingRules.problems(d), [])
    }

    func testDeletingARunLeavesTheMember() throws {
        try start()
        let id = try FramingPlacement.place(memberID: "P-1", buildingID: "B-1", floor: .first, at: .point(pt(12.5, 15)), saver: saver)
        let members = d.structure.members
        try FramingPlacement.remove(runID: id, writer: writer)
        XCTAssertEqual(d.runs, []); XCTAssertEqual(d.structure.members, members)
        XCTAssertEqual(sink.events.last?.event, .captureFramingRemoved)
        XCTAssertEqual(sink.events.last?.fields, ["visit_id": d.visitID, "run_id": id])
        try FramingPlacement.remove(runID: id, writer: writer)   // already gone: nothing happens
    }

    // MARK: the plan changed

    func testUseTheRoomsOutlineNowIsTheEngineersChoice() throws {
        try start()
        let id = try FramingPlacement.place(memberID: "J-1", buildingID: "B-1", floor: .first, at: .room("R-1"), saver: saver)
        let placed = run(id)!.values.points
        var w5 = d.floorplan.walls.first { $0.id == "W-5" }!
        w5.values.start = pt(14, 0); w5.values.end = pt(14, 30)
        try writer.apply(.upsertWall(w5))
        XCTAssertEqual(run(id)?.values.points, placed, "a rescan never moves what the engineer placed")
        XCTAssertEqual(FramingPlacement.detail(run: run(id)!, in: d), FramingPlanChecks.roomChanged)
        XCTAssertEqual(FramingPlacement.reviewWarnings(d).last,
                       "Framing to check, the plan changed since it was placed: 1. Open Structure, Framing on the plan.")
        try FramingPlacement.useRoomOutlineNow(runID: id, saver: saver)
        XCTAssertTrue(FramingGeometry.sameOutline(run(id)?.values.points ?? [], [pt(0, 0), pt(14, 0), pt(14, 30), pt(0, 30)]))
        XCTAssertEqual(FramingPlanChecks.toCheck(d), [])
        XCTAssertEqual(d.runs.count, 1)
    }

    // MARK: the sketch (no scan)

    func testNoScanMeansSketchFrameAndEstimated() throws {
        try startUnscanned()
        let room = try FramingPlacement.addSketchRoom(name: " Kitchen ", buildingID: "B-1", floor: .first, from: pt(12, 30), to: pt(0, 0), saver: saver)
        XCTAssertEqual(room, "SK-1")
        XCTAssertEqual(d.sketches[0].values.name, "Kitchen"); XCTAssertEqual(d.sketches[0].evidence.method, .estimated)
        let area = try FramingPlacement.place(memberID: "J-1", buildingID: "B-1", floor: .first, at: .sketchRoom(room), saver: saver)
        XCTAssertEqual(run(area)?.values.frame, .sketch); XCTAssertEqual(run(area)?.evidence.method, .estimated)
        XCTAssertEqual(run(area)?.values.sketchRoomID, "SK-1"); XCTAssertNil(run(area)?.values.roomID)
        XCTAssertEqual(run(area)?.values.points, [pt(0, 0), pt(12, 0), pt(12, 30), pt(0, 30)])
        let post = try FramingPlacement.place(memberID: "P-1", buildingID: "B-1", floor: .first, at: .point(pt(12, 15)), saver: saver)
        XCTAssertEqual(run(post)?.evidence.method, .estimated, "a sketch position is never 'seen' or 'measured'")
        let wall = try FramingPlacement.sketchBearingWall(buildingID: "B-1", floor: .first, from: pt(12, 0), to: pt(12, 30), saver: saver)
        XCTAssertNil(run(wall)?.values.wallID)
        XCTAssertEqual(run(wall)?.evidence.nullReasons, ["wall_id": "No room scan on this floor"])
        XCTAssertEqual(run(wall)?.values.points, [pt(12, 0), pt(12, 30)])
        XCTAssertEqual(FramingRules.problems(d), [])
        XCTAssertEqual(message { try FramingPlacement.addSketchRoom(name: "", buildingID: "B-1", floor: .first, from: pt(0, 0), to: pt(5, 5), saver: saver) },
                       "Give the room a name.")
        XCTAssertEqual(message { try FramingPlacement.place(memberID: "J-1", buildingID: "B-1", floor: .first, at: .room("R-1"), saver: saver) },
                       "That room is not on this floor's plan.")
        XCTAssertTrue(FramingPlacement.sketchNotice.hasPrefix("Sketch, not to scale"))
    }

    func testSketchIsNotOfferedOnAScannedFloor() throws {
        try start()
        XCTAssertEqual(message { try FramingPlacement.addSketchRoom(name: "Kitchen", buildingID: "B-1", floor: .first, from: pt(0, 0), to: pt(5, 5), saver: saver) },
                       "This floor is scanned: its rooms come from the scan.")
        XCTAssertEqual(message { try FramingPlacement.sketchBearingWall(buildingID: "B-1", floor: .first, from: pt(0, 0), to: pt(5, 5), saver: saver) },
                       "This floor is scanned: tap the wall itself.")
        XCTAssertEqual(FramingPlacement.options(at: pt(5, 5), buildingID: "B-1", floor: .first, in: d).frame, .floorplan)
    }

    func testFloorScannedAfterASketchBlocksFinishingUntilTheSketchIsRemoved() throws {
        try startUnscanned()
        let room = try FramingPlacement.addSketchRoom(name: "Kitchen", buildingID: "B-1", floor: .first, from: pt(0, 0), to: pt(12, 30), saver: saver)
        try FramingPlacement.place(memberID: "J-1", buildingID: "B-1", floor: .first, at: .sketchRoom(room), saver: saver)
        try FramingPlacement.place(memberID: "CJ-1", buildingID: "B-1", floor: .second, at: .rectangle(pt(0, 0), pt(40, 30)), saver: saver)
        XCTAssertEqual(FramingPlacement.reviewBlockers(d), [])
        // The first floor is scanned later in the same visit.
        for w in try flowSampleDraft().floorplan.walls where w.values.floorID == .first {
            var w = w; w.values.wallTypeID = nil; w.values.thicknessIn = nil
            w.evidence.nullReasons["wall_type_id"] = "Not assigned yet"; w.evidence.nullReasons["thickness_in"] = "Not assigned yet"
            w.evidence.methodByField = [:]
            try writer.apply(.upsertWall(w))
        }
        XCTAssertTrue(FramingPlacement.hasStaleSketch(buildingID: "B-1", floor: .first, in: d))
        XCTAssertFalse(FramingPlacement.hasStaleSketch(buildingID: "B-1", floor: .second, in: d))
        let blockers = FramingPlacement.reviewBlockers(d)
        XCTAssertEqual(blockers, ["First floor was scanned after framing was sketched on it. Open Structure, Framing on the plan, "
                                  + "and tap Remove the sketch."])
        let outcome = ReviewOutcome(canSeal: true, blocking: [], warnings: []).addingFloorPlanChecks(d)
        XCTAssertTrue(outcome.blocking.contains(blockers[0])); XCTAssertFalse(outcome.canSeal)
        XCTAssertEqual(outcome.targets[blockers[0]]?.step, .structure)
        try FramingPlacement.removeSketch(buildingID: "B-1", floor: .first, writer: writer)
        XCTAssertEqual(d.sketches, []); XCTAssertEqual(d.runs.map(\.values.memberID), ["CJ-1"], "the second floor's sketch stays")
        XCTAssertEqual(FramingPlacement.reviewBlockers(d), [])
        XCTAssertNotNil(d.structure.members.first { $0.id == "J-1" }, "the member stays, to be placed on the scanned plan")
    }

    // MARK: what a tap offers

    func testTapOptionsAndKinds() throws {
        try start()
        try FramingPlacement.place(memberID: "J-1", buildingID: "B-1", floor: .first, at: .room("R-1"), saver: saver)
        var o = FramingPlacement.options(at: pt(5, 10), buildingID: "B-1", floor: .first, in: d)
        XCTAssertEqual(o, .init(frame: .floorplan, existing: ["FP-1"], roomID: "R-1", sketchRoomID: nil, wallID: nil, wallIsBearing: false))
        XCTAssertEqual(FramingPlacement.kinds(forDrag: false, options: o), [.joists, .ceilingJoists, .rafters, .post])
        XCTAssertEqual(FramingPlacement.kinds(forDrag: true, options: o), [.joists, .ceilingJoists, .rafters, .beam, .girder, .header])
        // Next to an outside wall not marked bearing yet: the bearing wall choice appears.
        o = FramingPlacement.options(at: pt(39.5, 10), buildingID: "B-1", floor: .first, in: d)
        XCTAssertEqual(o.wallID, "W-2"); XCTAssertFalse(o.wallIsBearing)
        XCTAssertTrue(FramingPlacement.kinds(forDrag: false, options: o).contains(.bearingWall))
        // W-5 is already bearing and on the framing plan: not offered again.
        try FramingPlacement.confirmBearing(wallID: "W-5", saver: saver)
        o = FramingPlacement.options(at: pt(12.6, 10), buildingID: "B-1", floor: .first, in: d)
        XCTAssertEqual(o.wallID, "W-5"); XCTAssertTrue(o.wallIsBearing)
        XCTAssertFalse(FramingPlacement.kinds(forDrag: false, options: o).contains(.bearingWall))
        // Outside every room: a post only.
        o = FramingPlacement.options(at: pt(60, 60), buildingID: "B-1", floor: .first, in: d)
        XCTAssertEqual(FramingPlacement.kinds(forDrag: false, options: o), [.post])
    }

    func testGestureToPlace() throws {
        try start()
        let inKitchen = FramingPlacement.options(at: pt(5, 10), buildingID: "B-1", floor: .first, in: d)
        let outside = FramingPlacement.options(at: pt(60, 60), buildingID: "B-1", floor: .first, in: d)
        XCTAssertEqual(FramingPlacement.place(for: .joists, start: pt(5, 10), end: nil, options: inKitchen), .room("R-1"))
        XCTAssertNil(FramingPlacement.place(for: .joists, start: pt(60, 60), end: nil, options: outside), "no room there: drag the area")
        XCTAssertEqual(FramingPlacement.place(for: .rafters, start: pt(5, 10), end: pt(9, 20), options: inKitchen), .rectangle(pt(5, 10), pt(9, 20)))
        XCTAssertEqual(FramingPlacement.place(for: .post, start: pt(5, 10), end: nil, options: inKitchen), .point(pt(5, 10)))
        XCTAssertNil(FramingPlacement.place(for: .post, start: pt(5, 10), end: pt(9, 20), options: inKitchen))
        XCTAssertEqual(FramingPlacement.place(for: .beam, start: pt(5, 10), end: pt(9, 20), options: inKitchen), .line(pt(5, 10), pt(9, 20)))
        XCTAssertNil(FramingPlacement.place(for: .beam, start: pt(5, 10), end: nil, options: inKitchen), "a tap is not a line")
        XCTAssertNil(FramingPlacement.place(for: .bearingWall, start: pt(5, 10), end: pt(9, 20), options: inKitchen), "never through a member")
    }

    func testSketchTapOptions() throws {
        try startUnscanned()
        let room = try FramingPlacement.addSketchRoom(name: "Kitchen", buildingID: "B-1", floor: .first, from: pt(0, 0), to: pt(12, 30), saver: saver)
        let o = FramingPlacement.options(at: pt(5, 5), buildingID: "B-1", floor: .first, in: d)
        XCTAssertEqual(o.frame, .sketch); XCTAssertEqual(o.sketchRoomID, room); XCTAssertNil(o.roomID); XCTAssertNil(o.wallID)
        XCTAssertEqual(FramingPlacement.kinds(forDrag: true, options: o).last, .bearingWall, "a sketched bearing wall is a dragged line")
        XCTAssertEqual(FramingPlacement.kinds(forDrag: false, options: o), [.joists, .ceilingJoists, .rafters, .post])
    }

    func testCandidatesListUnplacedMembersFirstAndNeverByID() throws {
        try start { d in
            var second = d.structure.members.first { $0.id == "J-1" }!
            second.id = "J-2"; second.values.location = "Over the living room"; second.values.nominal = nil
            second.evidence.nullReasons["nominal"] = "Covered"
            d.structure.members.append(second)
        }
        try FramingPlacement.place(memberID: "J-1", buildingID: "B-1", floor: .first, at: .room("R-1"), saver: saver)
        let c = FramingPlacement.candidates(.joists, in: d)
        XCTAssertEqual(c.map(\.id), ["J-2", "J-1"])
        XCTAssertEqual(FramingPlacement.title(member: c[0], in: d), "Floor joist, Over the living room · 1 1/2\" x 7 1/4\" @ 16\"",
                       "no nominal size on record: the measured size, never a guessed name")
        XCTAssertEqual(FramingPlacement.candidates(.bearingWall, in: d), [])
        XCTAssertEqual(FramingPlacement.candidates(.beam, in: d), [])
        XCTAssertEqual(FramingPlacement.floors(d).map(\.floor), [.first, .second])
    }

    func testExtentAndNewMemberHelpers() throws {
        try start()
        XCTAssertEqual(Set(FramingPlacement.extent(buildingID: "B-1", floor: .first, in: d).map(\.xFt)), [0, 12.5, 40])
        XCTAssertEqual(FramingPlacement.extent(buildingID: "B-1", floor: .third, in: d),
                       [pt(0, 0), pt(40, 30)], "no scan: the empty sketch grid")
        let before = Set(d.structure.members.map(\.id))
        XCTAssertNil(FramingPlacement.newMember(of: .beam, notIn: before, in: d))
        var form = MemberForm(type: .beam, floorID: .first)
        form.location = "Over the garage door"
        _ = form.cantCheckTheRest("Covered by drywall")
        try saver.save(form)
        XCTAssertEqual(FramingPlacement.newMember(of: .beam, notIn: before, in: d), "BM-1")
        XCTAssertNil(FramingPlacement.newMember(of: .post, notIn: before, in: d))
        try FramingPlacement.place(memberID: "BM-1", buildingID: "B-1", floor: .first, at: .unknown(reason: "No access to see it"), saver: saver)
        XCTAssertEqual(FramingPlacement.runs(buildingID: "B-1", floor: .first, in: d).map(\.id), ["FP-1"])
        XCTAssertEqual(FramingPlacement.runs(buildingID: "B-1", floor: .second, in: d), [])
    }

    // MARK: the card and the review

    func card() -> StepTask? {
        StepTasks.groups(.structure, in: d).flatMap(\.tasks).first { $0.id == "framingplan" }
    }

    func testCardOnTheStructureStepIsOptionalAndCountsPlacedMembers() throws {
        try start()
        var c = try XCTUnwrap(card())
        XCTAssertEqual(c.title, "Framing on the plan"); XCTAssertEqual(c.action, .framingPlan)
        XCTAssertFalse(c.required); XCTAssertEqual(c.itemIDs, []); XCTAssertEqual(c.detail, "0 of 5 placed"); XCTAssertEqual(c.status, .todo)
        XCTAssertEqual(c.actionTitle, "Open")
        XCTAssertEqual(StepTasks.groups(.structure, in: d).first { $0.tasks.contains { $0.id == "framingplan" } }?.title, "Framing")
        let open = StepTasks.openCount(.structure, in: d)
        try FramingPlacement.place(memberID: "J-1", buildingID: "B-1", floor: .first, at: .room("R-1"), saver: saver)
        c = try XCTUnwrap(card())
        XCTAssertEqual(c.status, .partly("1 of 5 placed")); XCTAssertEqual(c.actionTitle, "Edit")
        try FramingPlacement.markRestNotPlaced(buildingID: "B-1", saver: saver)
        // Round 3 review: "Not placed on the plan" is an answer, not a placement.
        c = try XCTUnwrap(card())
        XCTAssertEqual(c.detail, "1 of 5 placed, 4 marked not placed")
        XCTAssertEqual(c.status, .partly("4 not placed"))
        XCTAssertEqual(FramingPlacement.progress(d).placed, 1)
        XCTAssertEqual(StepTasks.openCount(.structure, in: d), open, "never counted as something left to do")
        // Placing one of them for real counts it.
        try FramingPlacement.place(memberID: "P-1", buildingID: "B-1", floor: .first, at: .point(pt(5, 5)), saver: saver)
        XCTAssertEqual(try XCTUnwrap(card()).detail, "2 of 5 placed, 3 marked not placed")
    }

    func testReviewSaysWhatIsNotPlacedAndNeverBlocksOnIt() throws {
        try start()
        try FramingPlacement.place(memberID: "J-1", buildingID: "B-1", floor: .first, at: .room("R-1"), saver: saver)
        try FramingPlacement.place(memberID: "CJ-1", buildingID: "B-1", floor: .second, at: .room("R-3"), saver: saver)
        let base = ReviewOutcome(canSeal: true, blocking: [], warnings: ["Something else"])
        let o = base.addingFloorPlanChecks(d)
        XCTAssertTrue(o.canSeal, "placing framing is optional in this round")
        XCTAssertEqual(o.blocking, [])
        XCTAssertEqual(o.warnings, ["Something else", "Framing not placed on the plan: 3 (Rafter, Whole roof; Header, Over window O-2; "
                                    + "Post, Crawl space under W-5, mid-length). Optional: Structure, Framing on the plan."])
        try FramingPlacement.markRestNotPlaced(buildingID: "B-1", saver: saver)
        XCTAssertEqual(base.addingFloorPlanChecks(d), base)
        // A visit with no members says nothing.
        try start { d in d.structure.members = [] }
        XCTAssertEqual(FramingPlacement.reviewWarnings(d), [])
        XCTAssertEqual(try XCTUnwrap(card()).detail, "Show where each joist, beam and post is")
    }

    func testCorrectionCountsCarriedRuns() throws {
        try start()
        let before = Correction.carriedCounts(d)
        try FramingPlacement.place(memberID: "P-1", buildingID: "B-1", floor: .first, at: .point(pt(12.5, 15)), saver: saver)
        XCTAssertEqual(Correction.carriedCounts(d).new, before.new + 1)
    }
}
