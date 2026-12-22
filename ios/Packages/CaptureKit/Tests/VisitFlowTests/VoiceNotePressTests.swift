import CaptureModels
import Foundation
import XCTest
@testable import VisitFlow

/// Spec: "Voice notes: hold a button and talk. Each note is tied to the room and the active photo or scan."
/// Hold to talk is the main way; a short tap still starts and stops (D-SPEC-1). Made-up data only.
final class VoiceNotePressTests: XCTestCase {
    func testHoldRecordsWhileHeldAndStopsOnRelease() {
        let down = VoiceNotePress.pressDown(recording: false)
        XCTAssertEqual(down.action, .start)
        XCTAssertFalse(down.stopOnRelease)
        XCTAssertEqual(VoiceNotePress.release(heldSeconds: 3.0, stopOnRelease: down.stopOnRelease), .stop,
                       "letting go after holding saves the note")
        XCTAssertEqual(VoiceNotePress.release(heldSeconds: VoiceNotePress.holdSeconds, stopOnRelease: false), .stop)
    }

    func testShortTapStartsAndASecondTapStops() {
        let first = VoiceNotePress.pressDown(recording: false)
        XCTAssertEqual(first.action, .start)
        XCTAssertEqual(VoiceNotePress.release(heldSeconds: 0.2, stopOnRelease: first.stopOnRelease), .none,
                       "a short tap leaves the recording running")
        let second = VoiceNotePress.pressDown(recording: true)
        XCTAssertEqual(second.action, .none)
        XCTAssertTrue(second.stopOnRelease)
        XCTAssertEqual(VoiceNotePress.release(heldSeconds: 0.1, stopOnRelease: second.stopOnRelease), .stop)
    }

    func testWordsOnTheButtonFollowHowTheRecordingWasStarted() {
        XCTAssertEqual(VoiceNotePress.idleTitle, "Hold to talk")
        XCTAssertEqual(VoiceNotePress.idleSubtitle, "Or tap to start, tap again to stop")
        XCTAssertEqual(VoiceNotePress.recordingHint(held: true), "Let go to save")
        XCTAssertEqual(VoiceNotePress.recordingHint(held: false), "Tap to stop and save")
    }

    func testAccessibilityExplainsBothWays() {
        let idle = VoiceNotePress.accessibilityHint(recording: false)
        XCTAssertTrue(idle.contains("hold"), idle)
        XCTAssertTrue(idle.contains("double-tap"), idle)
        XCTAssertEqual(VoiceNotePress.accessibilityLabel(recording: false), "Voice note: hold to talk, or tap to start and stop")
        XCTAssertEqual(VoiceNotePress.accessibilityLabel(recording: true), "Stop and save voice note")
    }

    // MARK: tied to the room and the active photo

    private func photo(_ id: String, room: String?, at: String) -> PhotoMeta {
        PhotoMeta(id: id, takenAt: at, takenBy: "ENG-TEST", roomID: room, checklistItemIDs: [],
                  elementIDs: [], wallID: nil, gps: nil, pose: nil, widthPx: 4032, heightPx: 3024, nullReasons: [:])
    }

    func testNoteTakesTheRoomAndPhotoJustTaken() {
        let now = Timestamps.date("2026-12-21T10:05:00Z")!
        let photos = [photo("IMG_001", room: "R-1", at: "2026-12-21T09:00:00Z"),
                      photo("IMG_002", room: "R-2", at: "2026-12-21T10:03:30Z")]
        let tie = NoteTie.resolve(roomID: nil, photoID: nil, photos: photos, now: now)
        XCTAssertEqual(tie.roomID, "R-2")
        XCTAssertEqual(tie.photoID, "IMG_002")
    }

    func testAnOldPhotoIsNotTheActiveOne() {
        let now = Timestamps.date("2026-12-21T10:30:00Z")!
        let tie = NoteTie.resolve(roomID: nil, photoID: nil,
                                  photos: [photo("IMG_001", room: "R-1", at: "2026-12-21T10:00:00Z")], now: now)
        XCTAssertNil(tie.roomID)
        XCTAssertNil(tie.photoID)
    }

    func testTheScreensOwnRoomWinsAndAPhotoFromAnotherRoomIsNotUsed() {
        let now = Timestamps.date("2026-12-21T10:05:00Z")!
        let photos = [photo("IMG_002", room: "R-2", at: "2026-12-21T10:04:00Z")]
        let other = NoteTie.resolve(roomID: "R-1", photoID: nil, photos: photos, now: now)
        XCTAssertEqual(other.roomID, "R-1")
        XCTAssertNil(other.photoID, "never tie a note to a photo of a different room")
        let same = NoteTie.resolve(roomID: "R-2", photoID: nil, photos: photos, now: now)
        XCTAssertEqual(same.photoID, "IMG_002")
        let explicit = NoteTie.resolve(roomID: nil, photoID: "IMG_009", photos: photos, now: now)
        XCTAssertEqual(explicit.photoID, "IMG_009")
    }
}
