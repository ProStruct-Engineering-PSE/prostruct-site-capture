import CaptureCore
import CaptureModels
import FloorPlan
import Foundation
import XCTest
@testable import Capture3D

final class ScanFrameRegistryTests: XCTestCase {
    let level = SharedFrame.referenceTie(buildingID: "B-1", origin: .identity, floorYM: 0)

    func testIDsAreNeverReused() {
        var r = ScanFrameRegistry(file: nil, projectNumber: "0000000001", visitID: "V20261218-M3SH8VD2")
        XCTAssertEqual(r.open(kind: .roomplanSession, label: "First floor", startedAt: "2026-12-18T17:06:00Z"), "SF-1")
        XCTAssertEqual(r.open(kind: .arSession, label: "Attic", startedAt: "2026-12-18T17:10:00Z"), "SF-2")
        // A file that already has SF-1 and SF-4 continues at SF-5.
        var f = r.file
        f.frames[1].id = "SF-4"
        var r2 = ScanFrameRegistry(file: f, projectNumber: "0000000001", visitID: "V20261218-M3SH8VD2")
        XCTAssertEqual(r2.open(kind: .arSession, label: "Exterior", startedAt: "2026-12-18T17:20:00Z"), "SF-5")
        XCTAssertEqual(r2.file.frames.map(\.id), ["SF-1", "SF-4", "SF-5"])
        // A new frame is untied, with a reason, so the package stays valid if the engineer never places it.
        XCTAssertNil(r2.tie(of: "SF-5"))
        XCTAssertEqual(r2.file.frames[2].nullReasons["to_building"], ScanFrameRegistry.notPlacedReason)
    }

    func testRoomInOneFrameOnly() throws {
        var r = ScanFrameRegistry(file: nil, projectNumber: "0000000001", visitID: "V20261218-M3SH8VD2")
        let a = r.open(kind: .roomplanSession, label: "First floor", startedAt: "2026-12-18T17:06:00Z")
        let b = r.open(kind: .roomplanSession, label: "Second floor", startedAt: "2026-12-18T17:30:00Z")
        try r.addRoom("R-1", to: a)
        try r.addRoom("R-1", to: a)  // again: no-op
        XCTAssertEqual(r.file.frames[0].roomIDs, ["R-1"])
        XCTAssertThrowsError(try r.addRoom("R-1", to: b)) { XCTAssertEqual($0 as? RegistryError, .roomInOtherFrame("R-1", a)) }
        XCTAssertThrowsError(try r.addRoom("R-2", to: "SF-9")) { XCTAssertEqual($0 as? RegistryError, .unknownFrame("SF-9")) }
    }

    func testTieAndUntie() throws {
        var r = ScanFrameRegistry(file: nil, projectNumber: "0000000001", visitID: "V20261218-M3SH8VD2")
        let a = r.open(kind: .roomplanSession, label: "First floor", startedAt: "2026-12-18T17:06:00Z")
        try r.tie(a, level)
        XCTAssertEqual(r.tie(of: a), level)
        XCTAssertNil(r.file.frames[0].nullReasons["to_building"])
        // Refuses a tilted tie.
        var tilted = level
        tilted.transformM = FrameMath.identity
        XCTAssertThrowsError(try r.tie(a, tilted)) { XCTAssertEqual($0 as? RegistryError, .notLevel) }
        // world_map naming an unknown frame.
        XCTAssertThrowsError(try r.tie(a, SharedFrame.worldMapTie(copying: level, viaFrameID: "SF-7"))) {
            XCTAssertEqual($0 as? RegistryError, .unknownFrame("SF-7"))
        }
        // Untie needs a reason of 3+ characters.
        XCTAssertThrowsError(try r.markUntied(a, reason: " ok ")) { XCTAssertEqual($0 as? RegistryError, .reasonTooShort) }
        try r.markUntied(a, reason: "No reference point visible from the hatch")
        XCTAssertNil(r.tie(of: a))
        XCTAssertEqual(r.file.frames[0].nullReasons["to_building"], "No reference point visible from the hatch")
    }

    func testRelocalisationCandidateIsNewestTiedFrameWithAMap() throws {
        var r = ScanFrameRegistry(file: nil, projectNumber: "0000000001", visitID: "V20261218-M3SH8VD2")
        let a = r.open(kind: .roomplanSession, label: "First floor", startedAt: "2026-12-18T17:06:00Z")
        let b = r.open(kind: .roomplanSession, label: "Second floor", startedAt: "2026-12-18T17:30:00Z")
        let c = r.open(kind: .arSession, label: "Crawl space", startedAt: "2026-12-18T17:40:00Z")
        try r.tie(a, level)
        try r.tie(b, SharedFrame.worldMapTie(copying: level, viaFrameID: a))
        XCTAssertEqual(r.relocalisationCandidate(framesWithMaps: [a, b, c]), b)  // c is not tied
        XCTAssertEqual(r.relocalisationCandidate(framesWithMaps: [a, c]), a)
        XCTAssertNil(r.relocalisationCandidate(framesWithMaps: [c]))
    }

    /// Journaled with setScanFrames, the registry comes back the same after the visit is reopened (crash replay).
    func testSurvivesJournalReplay() throws {
        let root = tempDir()
        let store = VisitStore(root: root)
        let draft = blankDraft()
        let s = try store.create(draft)
        var r = ScanFrameRegistry(file: s.draft.scanFrames, projectNumber: "0000000001", visitID: draft.visitID)
        let a = r.open(kind: .roomplanSession, label: "First floor", startedAt: "2026-12-18T17:06:00Z")
        try r.addRoom("R-1", to: a)
        try s.apply(.setScanFrames(r.file))
        try r.tie(a, level)
        _ = r.open(kind: .arSession, label: "Exterior", startedAt: "2026-12-18T17:50:00Z")
        try s.apply(.setScanFrames(r.file))
        let reopened = try VisitStore(root: root).open(visitID: draft.visitID)
        XCTAssertEqual(reopened.recovery.replayedLines, 2)
        let back = ScanFrameRegistry(file: reopened.draft.scanFrames, projectNumber: "0000000001", visitID: draft.visitID)
        XCTAssertEqual(back, r)
        var next = back
        XCTAssertEqual(next.open(kind: .arSession, label: "Attic", startedAt: "2026-12-18T18:00:00Z"), "SF-3")
    }
}
