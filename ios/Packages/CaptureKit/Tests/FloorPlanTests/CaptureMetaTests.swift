import CaptureModels
import XCTest
@testable import FloorPlan

final class CaptureMetaTests: XCTestCase {
    func testPhotoOutsideScanAndWithoutGPS() throws {
        var d = makeDraft()
        XCTAssertEqual(CaptureMeta.nextPhotoID(in: d), "IMG_001")
        let m = try CaptureMeta.photo(id: CaptureMeta.nextPhotoID(in: d), takenAt: at, takenBy: engineer, roomID: "R-1",
                                      checklistItemIDs: ["FR-1"], elementIDs: ["J-1"], wallID: nil, gps: nil,
                                      gpsNullReason: nil, pose: nil, poseNullReason: nil, widthPx: 4032,
                                      heightPx: 3024)
        XCTAssertEqual(m.file, "photos/IMG_001.jpg")
        XCTAssertEqual(m.nullReasons, ["gps": CaptureMeta.gpsUnavailableReason,
                                       "pose": "Taken outside a room scan (shared scan frame is v2)"])
        try VisitChange.addPhoto(m).apply(to: &d)
        XCTAssertEqual(CaptureMeta.nextPhotoID(in: d), "IMG_002")
        let json = String(decoding: try PackageJSON.encode(m), as: UTF8.self)
        XCTAssertTrue(json.contains("\"pose\" : null"))
        XCTAssertTrue(json.contains("\"gps\" : null"))
    }

    func testPhotoInScanWithPose() throws {
        let identity: [Double] = [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0.5, 1.4, -2, 1]
        let pose = try XCTUnwrap(CaptureMeta.cameraPose(roomID: "R-3", transform: identity))
        XCTAssertEqual(pose.frame, "scan:R-3")
        XCTAssertNil(CaptureMeta.cameraPose(roomID: "R-3", transform: [1, 2, 3]))
        XCTAssertNil(CaptureMeta.cameraPose(roomID: "R-3", transform: Array(repeating: .nan, count: 16)))
        let m = try CaptureMeta.photo(id: "IMG_007", takenAt: at, takenBy: engineer, roomID: "R-3", checklistItemIDs: [],
                                      elementIDs: [], wallID: "W-2", gps: GPSFix(lat: 37, lon: -122, accuracyM: 5),
                                      gpsNullReason: nil, pose: pose, poseNullReason: nil, widthPx: 3840,
                                      heightPx: 2880)
        XCTAssertEqual(m.nullReasons, [:])
        XCTAssertThrowsError(try CaptureMeta.photo(id: "IMG_008", takenAt: at, takenBy: engineer, roomID: nil,
                                                   checklistItemIDs: [], elementIDs: [], wallID: nil, gps: nil,
                                                   gpsNullReason: "no", pose: nil, poseNullReason: nil, widthPx: 1,
                                                   heightPx: 1)) {
            XCTAssertEqual($0 as? CaptureMeta.Problem, .reasonTooShort(field: "gps"))
        }
        XCTAssertThrowsError(try CaptureMeta.photo(id: "IMG_008", takenAt: at, takenBy: engineer, roomID: nil,
                                                   checklistItemIDs: [], elementIDs: [], wallID: nil, gps: nil,
                                                   gpsNullReason: nil, pose: nil, poseNullReason: nil, widthPx: 0,
                                                   heightPx: 1)) {
            XCTAssertEqual($0 as? CaptureMeta.Problem, .badImageSize)
        }
    }

    func testNoteTranscriptOrReason() throws {
        let d = makeDraft()
        XCTAssertEqual(CaptureMeta.nextNoteID(in: d), "NOTE_001")
        let ok = try CaptureMeta.note(id: "NOTE_001", recordedAt: at, recordedBy: engineer, durationS: 6.23,
                                      roomID: "R-1", photoID: "IMG_014", checklistItemID: "FR-1",
                                      transcript: " Joists are 2x8 at 16. ", transcriptNullReason: nil, locale: "en-US")
        XCTAssertEqual(ok.transcript, "Joists are 2x8 at 16.")
        XCTAssertEqual(ok.durationS, 6.2)
        XCTAssertEqual(ok.audioFile, "notes/NOTE_001.m4a")
        XCTAssertEqual(ok.nullReasons, [:])

        let none = try CaptureMeta.note(id: "NOTE_002", recordedAt: at, recordedBy: engineer, durationS: 4,
                                        roomID: nil, photoID: nil, checklistItemID: nil, transcript: nil,
                                        transcriptNullReason: nil, locale: "en-US")
        XCTAssertNil(none.transcript)
        XCTAssertEqual(none.nullReasons["transcript"], "On-device speech recognition was not available")
        let empty = try CaptureMeta.note(id: "NOTE_003", recordedAt: at, recordedBy: engineer, durationS: 1,
                                         roomID: nil, photoID: nil, checklistItemID: nil, transcript: "  ",
                                         transcriptNullReason: nil, locale: "en-US")
        XCTAssertEqual(empty.nullReasons["transcript"], CaptureMeta.transcriptEmptyReason)
    }

    func testNextIDsSkipFilesAlreadyOnDisk() {
        let d = makeDraft()
        let onDisk: Set<String> = ["photos/IMG_001.jpg", "photos/IMG_002.jpg", "notes/NOTE_001.m4a"]
        XCTAssertEqual(CaptureMeta.nextPhotoID(in: d, fileExists: { onDisk.contains($0) }), "IMG_003")
        XCTAssertEqual(CaptureMeta.nextNoteID(in: d, fileExists: { onDisk.contains($0) }), "NOTE_002")
        XCTAssertEqual(CaptureMeta.nextPhotoID(in: d), "IMG_001")
    }
}
