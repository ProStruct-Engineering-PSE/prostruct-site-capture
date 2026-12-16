import CaptureModels
import XCTest
@testable import FloorPlan

// A1 (first iPhone test): while a Mac mirrored the phone's screen, iOS gave the app black video and silent audio.
// Photos with every pixel 0 (EXIF exposure 0, ISO 0) and a ~3 s voice note whose file held 0.02 s at -120 dB were
// saved and completed their checklist items.
final class CaptureQualityTests: XCTestCase {
    func lumas(_ value: UInt8, count: Int = 64 * 48) -> [UInt8] { [UInt8](repeating: value, count: count) }

    func testAllBlackPhotoIsBlank() {
        let s = ImageStats(luma: lumas(0))
        XCTAssertEqual(PhotoCheck.evaluate(s, exif: PhotoExif(exposureS: 0, iso: 0)), .blank)
        XCTAssertEqual(PhotoCheck.evaluate(s, exif: nil), .blank, "the pixels alone are enough")
    }

    func testBlackWithJPEGNoiseIsStillBlank() {
        var px = lumas(0); px[10] = 2; px[200] = 1
        XCTAssertEqual(PhotoCheck.evaluate(ImageStats(luma: px), exif: nil), .blank)
    }

    func testRealButDarkAtticPhotoIsKeptWithAWarning() {
        // Mostly very dark with some detail (a joist edge lit by a flashlight).
        var px = lumas(6)
        for i in stride(from: 0, to: px.count, by: 37) { px[i] = 40 }
        let s = ImageStats(luma: px)
        XCTAssertEqual(PhotoCheck.evaluate(s, exif: PhotoExif(exposureS: 1.0 / 15, iso: 2000)), .dark)
    }

    func testUniformDarkGreyWithRealExposureIsDarkNotBlank() {
        // A dark crawl space wall: flat but not zero, and the camera really exposed (ISO and time > 0).
        XCTAssertEqual(PhotoCheck.evaluate(ImageStats(luma: lumas(8)), exif: PhotoExif(exposureS: 0.25, iso: 3200)),
                       .dark)
    }

    func testZeroExposureAndIsoWithNearBlackPixelsIsBlank() {
        XCTAssertEqual(PhotoCheck.evaluate(ImageStats(luma: lumas(4)), exif: PhotoExif(exposureS: 0, iso: 0)), .blank)
    }

    func testNormalPhotoIsOK() {
        let px = (0..<(64 * 48)).map { UInt8(truncatingIfNeeded: $0 % 200 + 20) }
        XCTAssertEqual(PhotoCheck.evaluate(ImageStats(luma: px), exif: PhotoExif(exposureS: 1.0 / 60, iso: 100)), .ok)
    }

    func testEmptyStatsAreBlank() {
        XCTAssertEqual(PhotoCheck.evaluate(ImageStats(luma: []), exif: nil), .blank)
    }

    func testVoiceNoteDurationComesFromTheFile() {
        // The mirroring case: held about 3 s, the file has 0.02 s.
        let r = VoiceNoteCheck.evaluate(fileDurationS: 0.02, heldS: 3.1, peakDB: -120)
        XCTAssertEqual(r, .rejected(.fileTooShort))
        XCTAssertEqual(VoiceNoteCheck.evaluate(fileDurationS: 3.0, heldS: 3.1, peakDB: -120), .rejected(.silent))
        XCTAssertEqual(VoiceNoteCheck.evaluate(fileDurationS: 3.0, heldS: 3.1, peakDB: -18), .ok(durationS: 3.0))
        XCTAssertEqual(VoiceNoteCheck.evaluate(fileDurationS: nil, heldS: 3.1, peakDB: nil), .rejected(.unreadable))
    }

    func testFileMuchShorterThanTheHoldIsRejectedButSmallDifferencesAreFine() {
        XCTAssertEqual(VoiceNoteCheck.evaluate(fileDurationS: 1.0, heldS: 4.0, peakDB: -20), .rejected(.fileTooShort))
        XCTAssertEqual(VoiceNoteCheck.evaluate(fileDurationS: 3.7, heldS: 4.0, peakDB: -20), .ok(durationS: 3.7))
        XCTAssertEqual(VoiceNoteCheck.evaluate(fileDurationS: 0.3, heldS: 0.35, peakDB: -20), .rejected(.tooShort))
    }

    func testQuietRoomIsNotDigitalSilence() {
        // A quiet room still has noise around -60 dB; digital silence is about -120 dB.
        XCTAssertEqual(VoiceNoteCheck.evaluate(fileDurationS: 2, heldS: 2, peakDB: -62), .ok(durationS: 2))
    }

    func testMessagesArePlain() {
        XCTAssertTrue(PhotoCheck.blankMessage.contains("no picture"))
        XCTAssertTrue(ScreenCaptureWarning.text.contains("Screen mirroring can block the camera and microphone"))
        for r in [VoiceNoteCheck.Reason.fileTooShort, .silent, .tooShort, .unreadable] {
            XCTAssertFalse(r.message.isEmpty); XCTAssertFalse(r.code.isEmpty)
        }
    }
}
