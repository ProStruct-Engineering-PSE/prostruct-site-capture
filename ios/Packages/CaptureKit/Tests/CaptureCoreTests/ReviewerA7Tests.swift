import CaptureModels
import Foundation
import XCTest
@testable import CaptureCore

// Independent review of A7: "log store.recovered_after_crash only when something was really recovered".
final class ReviewerA7Tests: XCTestCase {
    var root: URL!
    override func setUp() { root = tempDir() }
    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    // A room scanned in a second AR session (or on the second floor) waits for alignment: RoomScanScreen.save() imports
    // its scan files, journals addRoomScan, sends a plan with NO room record (CapturePlanner.roomScanned -> pending),
    // then exportFloorModel() still writes floorplan_<floor>.usdz from sessionRooms. VisitFiles.referencedFiles only
    // knows the floor model once a floorplan room record of a scanned room exists, so a normal reopen lists it as an
    // orphan and logs store.recovered_after_crash again.
    func testFloorModelOfARoomWaitingForAlignmentIsAFalseRecovery() throws {
        let log = AppLog(directory: root.appendingPathComponent("Logs"))
        let s = try VisitStore(root: root, log: log).create(try emptySampleDraft())
        try s.saveFile(Data([1, 2, 3]), at: PackageFormat.roomScan("R-1"))
        try s.saveFile(Data([4, 5, 6]), at: PackageFormat.roomScanData("R-1"))
        try s.apply(.addRoomScan(roomID: "R-1"))
        // (capture state change with R-1 in pendingRooms; no upsertRoom)
        try s.saveFile(Data([7, 8, 9]), at: PackageFormat.floorPlanModel(.second))
        let r = try VisitStore(root: root, log: log).open(visitID: s.visitID)
        XCTAssertEqual(r.orphanFiles, [], "nothing crashed: the floor model of a scanned (pending) room is known")
        XCTAssertFalse(events(log).contains(.storeRecoveredAfterCrash), "a normal reopen is not a crash")
    }

    // There is no screen that calls discardOrphan / markOrphanAttached (grep ios/App). An orphan from one real crash
    // therefore stays listed forever and every later normal reopen logs store.recovered_after_crash again.
    func testOneOldCrashIsReportedAsANewRecoveryOnEveryNormalReopen() throws {
        let log = AppLog(directory: root.appendingPathComponent("Logs"))
        let s = try VisitStore(root: root, log: log).create(try emptySampleDraft())
        try s.saveFile(Data([1, 2, 3]), at: "photos/IMG_001.jpg")   // crash before addPhoto was journaled
        _ = try VisitStore(root: root, log: log).open(visitID: s.visitID)  // first reopen: a real recovery
        let afterFirst = events(log).filter { $0 == .storeRecoveredAfterCrash }.count
        XCTAssertEqual(afterFirst, 1)
        _ = try VisitStore(root: root, log: log).open(visitID: s.visitID)  // second, normal reopen
        XCTAssertEqual(events(log).filter { $0 == .storeRecoveredAfterCrash }.count, afterFirst,
                       "nothing new was recovered on the second reopen")
    }
}
