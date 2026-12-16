import CaptureModels
import XCTest
@testable import FloorPlan

// A2: a new scan covering much of a room already on the plan. The engineer says: same open space (one room record,
// both uses in its name), a redo (replaces the room), or separate rooms. Made-up rooms.
final class OpenSpaceTests: XCTestCase {
    func send(_ changes: [VisitChange], to d: inout VisitDraft) throws {
        for c in changes { try JSONDecoder().decode(VisitChange.self, from: JSONEncoder().encode(c)).apply(to: &d) }
    }

    func scan(_ r: ScannedRoom, _ d: inout VisitDraft) throws -> CapturePlanner.Plan {
        let plan = try CapturePlanner.roomScanned(r, buildingID: "B-1", in: d, engineerID: engineer, recordedAt: at).plan
        try send(plan.changes, to: &d)
        return plan
    }

    func living() -> ScannedRoom {
        room("R-1", "Living room", prefix: "l", corners: [p(0, 0), p(20, 0), p(20, 15), p(0, 15)])
    }

    /// Dining end of the same space: open on the west (no wall), the same side of the other three walls.
    func diningEnd(frame: String = "session:A", t: Transform2D = .identity) -> ScannedRoom {
        ScannedRoom(roomID: "R-2", name: "Dining room", floor: .first, frame: frame, walls: [
            scanWall("d-s", t.apply(p(10, 0.05)), t.apply(p(20, 0.05))),
            scanWall("d-e", t.apply(p(19.95, 0)), t.apply(p(19.95, 15))),
            scanWall("d-n", t.apply(p(20, 14.97)), t.apply(p(10, 14.97))),
        ], openings: [], scanFile: PackageFormat.roomScan("R-2"))
    }

    func testSameOpenSpaceIsOneRoomWithBothUses() throws {
        var d = makeDraft()
        _ = try scan(living(), &d)
        let sink = MemoryEventSink()
        let plan = try CapturePlanner.roomScanned(diningEnd(), buildingID: "B-1", in: d, engineerID: engineer,
                                                  recordedAt: at, sink: sink).plan
        try send(plan.changes, to: &d)
        XCTAssertEqual(plan.overlaps.map(\.id), ["R-1|R-2"])
        XCTAssertGreaterThan(plan.overlaps[0].fraction, 0.9)
        XCTAssertEqual(plan.overlaps[0].question, "R-2 (Dining room) covers the same floor as R-1 (Living room): about "
                       + "\(plan.overlaps[0].percent)% of the smaller room. Same open space, or a redo of R-1?")
        XCTAssertTrue(sink.events.contains { $0.event == .captureRoomOverlapFound && $0.fields["room_id"] == "R-2" })
        XCTAssertEqual(RoomGaps.unresolved(in: d).filter { if case .overlap = $0.kind { return true }; return false }.count, 1,
                       "an undecided overlap keeps RM-1 open")

        let fold = try CapturePlanner.resolveOverlap(roomID: "R-2", otherRoomID: "R-1", decision: .openSpace, in: d,
                                                     engineerID: engineer, recordedAt: at, sink: sink)
        try send(fold.changes, to: &d)
        XCTAssertEqual(d.floorplan.rooms.map(\.id), ["R-1"], "no duplicate room record")
        let r = d.floorplan.rooms[0]
        XCTAssertEqual(r.values.name, "Living room / Dining room")
        XCTAssertEqual(r.values.wallIDs.count, 4)
        XCTAssertEqual(d.floorplan.walls.count, 4)
        XCTAssertTrue(d.floorplan.walls.allSatisfy { $0.values.side == .exterior })
        XCTAssertEqual(r.evidence.note, "Automatic note: Open space scanned in 2 parts (R-1, R-2): Living room / Dining room.")
        XCTAssertEqual(r.evidenceProblems(), [])
        XCTAssertEqual(RoomOverlap.questions(in: fold.state), [])
        XCTAssertEqual(fold.state.openSpaceParts, ["R-2": "R-1"])
        XCTAssertTrue(sink.events.contains { $0.event == .captureRoomOverlapResolved && $0.fields["decision"] == "openSpace" })
        XCTAssertTrue(sink.events.allSatisfy { Set($0.fields.keys).isDisjoint(with: LogPolicy.neverLogFields) })

        // A re-merge later (e.g. after an origin move) keeps one room.
        let again = try CapturePlanner.remerge(buildingID: "B-1", floors: nil, state: fold.state, draft: d,
                                               engineerID: engineer, recordedAt: at)
        try send(again.changes, to: &d)
        XCTAssertEqual(d.floorplan.rooms.map(\.id), ["R-1"])
        XCTAssertEqual(d.floorplan.walls.count, 4)
    }

    // Photos and notes taken during the folded scan must point at the room that still exists.
    func testPhotosAndNotesOfTheFoldedScanMoveToTheKeptRoom() throws {
        var d = makeDraft()
        _ = try scan(living(), &d)
        try send(try CapturePlanner.roomScanned(diningEnd(), buildingID: "B-1", in: d, engineerID: engineer,
                                                recordedAt: at).plan.changes, to: &d)
        let photo = try CaptureMeta.photo(id: "IMG_001", takenAt: at, takenBy: engineer, roomID: "R-2",
                                          checklistItemIDs: [], elementIDs: [], wallID: nil, gps: nil,
                                          gpsNullReason: "Not read during a room scan", pose: nil,
                                          poseNullReason: "Test photo", widthPx: 10, heightPx: 10)
        let note = try CaptureMeta.note(id: "NOTE_001", recordedAt: at, recordedBy: engineer, durationS: 2,
                                        roomID: "R-2", photoID: nil, checklistItemID: nil, transcript: nil,
                                        transcriptNullReason: "Transcription did not finish", locale: "en-US")
        try send([.addPhoto(photo), .addNote(note)], to: &d)
        for decision in [RoomOverlap.Decision.openSpace, .redo] {
            var copy = d
            try send(try CapturePlanner.resolveOverlap(roomID: "R-2", otherRoomID: "R-1", decision: decision, in: copy,
                                                       engineerID: engineer, recordedAt: at).changes, to: &copy)
            XCTAssertEqual(copy.photos.map(\.roomID), ["R-1"], "\(decision)")
            XCTAssertEqual(copy.notes.map(\.roomID), ["R-1"], "\(decision)")
        }
    }

    func testPartialOverlapIsAskedAndFoldsIntoOneOutline() throws {
        // Living part: open to the east. Dining part: open to the west. They share 8 ft of floor.
        var d = makeDraft()
        let livingPart = ScannedRoom(roomID: "R-1", name: "Living room", floor: .first, frame: "session:A", walls: [
            scanWall("l-s", p(0, 0), p(20, 0)), scanWall("l-n", p(20, 15), p(0, 15)), scanWall("l-w", p(0, 15), p(0, 0)),
        ], openings: [], scanFile: PackageFormat.roomScan("R-1"))
        let diningPart = ScannedRoom(roomID: "R-2", name: "Dining room", floor: .first, frame: "session:A", walls: [
            scanWall("d-s", p(12, 0.04), p(30, 0.04)), scanWall("d-e", p(30, 0), p(30, 15)),
            scanWall("d-n", p(30, 15.03), p(12, 15.03)),
        ], openings: [], scanFile: PackageFormat.roomScan("R-2"))
        _ = try scan(livingPart, &d)
        let plan = try scan(diningPart, &d)
        XCTAssertEqual(plan.overlaps.count, 1)
        XCTAssertEqual(plan.overlaps[0].fraction, 8.0 / 18.0, accuracy: 0.05)
        let fold = try CapturePlanner.resolveOverlap(roomID: "R-2", otherRoomID: "R-1", decision: .openSpace, in: d,
                                                     engineerID: engineer, recordedAt: at)
        try send(fold.changes, to: &d)
        XCTAssertEqual(d.floorplan.rooms.count, 1)
        XCTAssertEqual(d.floorplan.walls.count, 4, "south and north are each one wall, 30 ft long")
        XCTAssertEqual(d.floorplan.walls.map { $0.values.lengthFt.rounded() }.sorted(), [15, 15, 30, 30])
        XCTAssertEqual(RoomGaps.all(in: d).count, 0, "the joined outline is closed")
    }

    func testRedoReplacesTheRoom() throws {
        var d = makeDraft()
        _ = try scan(living(), &d)
        var again = room("R-2", "Living room", prefix: "x", corners: [p(0, 0), p(20.3, 0), p(20.3, 15), p(0, 15)])
        again.scanFile = PackageFormat.roomScan("R-2")
        let plan = try scan(again, &d)
        XCTAssertEqual(plan.overlaps.map(\.id), ["R-1|R-2"])
        let redo = try CapturePlanner.resolveOverlap(roomID: "R-2", otherRoomID: "R-1", decision: .redo, in: d,
                                                     engineerID: engineer, recordedAt: at)
        try send(redo.changes, to: &d)
        XCTAssertEqual(d.floorplan.rooms.map(\.id), ["R-1"])
        XCTAssertEqual(d.floorplan.rooms[0].values.scanFile, "scans/R-2.usdz", "the new scan is the room's scan")
        XCTAssertEqual(d.floorplan.walls.count, 4)
        XCTAssertEqual(d.floorplan.walls.map(\.values.lengthFt).max()!, 20.3, accuracy: 0.01)
        XCTAssertEqual(redo.state.rooms.keys.sorted(), ["R-1"])
        XCTAssertNil(redo.state.roomBuildings["R-2"])
        XCTAssertEqual(RoomOverlap.questions(in: redo.state), [])
        for r in d.floorplan.rooms { for id in r.values.wallIDs { XCTAssertTrue(d.floorplan.walls.contains { $0.id == id }) } }
    }

    func testSeparateRoomsAreNotAskedAgain() throws {
        var d = makeDraft()
        _ = try scan(living(), &d)
        _ = try scan(diningEnd(), &d)
        let keep = try CapturePlanner.resolveOverlap(roomID: "R-2", otherRoomID: "R-1", decision: .separate, in: d,
                                                     engineerID: engineer, recordedAt: at)
        try send(keep.changes, to: &d)
        XCTAssertEqual(RoomOverlap.questions(in: keep.state), [])
        XCTAssertEqual(d.floorplan.rooms.count, 2)
    }

    func testSmallOverlapFromScanNoiseIsNotAsked() throws {
        // Back-to-back rooms; the dining room's west face is scanned 0.2 ft INTO the kitchen (noise).
        var d = makeDraft()
        _ = try scan(room("R-1", "Kitchen", prefix: "k", corners: [p(0, 0), p(15, 0), p(15, 12), p(0, 12)]), &d)
        let plan = try scan(room("R-2", "Dining room", prefix: "d",
                                 corners: [p(14.8, 0), p(30, 0), p(30, 12), p(14.8, 12)]), &d)
        XCTAssertEqual(plan.overlaps, [])
        XCTAssertEqual(d.floorplan.rooms.count, 2)
        XCTAssertEqual(d.floorplan.walls.filter { $0.values.side == .interior }.count, 1, "still one shared wall")
    }

    func testRoomsScannedInDifferentSessionsAreComparedOnceAligned() throws {
        var d = makeDraft()
        _ = try scan(living(), &d)
        let sessionB = Transform2D(rotation: 0.7, translation: Vec2(-3, 2))
        let (waiting, onPlan) = try CapturePlanner.roomScanned(diningEnd(frame: "session:B", t: sessionB.inverse),
                                                               buildingID: "B-1", in: d, engineerID: engineer,
                                                               recordedAt: at)
        XCTAssertFalse(onPlan)
        XCTAssertEqual(waiting.overlaps, [], "not compared until aligned")
        try send(waiting.changes, to: &d)
        let fit = try FloorAlignment.solve([
            ReferencePair(label: "SE", reference: p(20, 0), other: sessionB.inverse.apply(p(20, 0))),
            ReferencePair(label: "NE", reference: p(20, 15), other: sessionB.inverse.apply(p(20, 15)))])
        let aligned = try CapturePlanner.aligned(frame: "session:B", transform: fit.transform, buildingID: "B-1", in: d,
                                                 engineerID: engineer, recordedAt: at)
        try send(aligned.changes, to: &d)
        XCTAssertEqual(aligned.overlaps.map(\.id), ["R-1|R-2"])
        XCTAssertEqual(d.floorplan.walls.count, 4, "same faces joined across sessions")
        let fold = try CapturePlanner.resolveOverlap(roomID: "R-2", otherRoomID: "R-1", decision: .openSpace, in: d,
                                                     engineerID: engineer, recordedAt: at)
        try send(fold.changes, to: &d)
        XCTAssertEqual(d.floorplan.rooms.map(\.values.name), ["Living room / Dining room"])
        XCTAssertTrue(d.floorplan.walls.allSatisfy { $0.values.side == .exterior })
    }

    func testScanScreenHint() {
        XCTAssertEqual(RoomOverlap.scanHint, "Open space? Scan it once, as one room.")
    }
}
