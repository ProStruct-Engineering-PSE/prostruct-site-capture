import CaptureModels
import XCTest
@testable import FloorPlan

// Independent review of A1 thresholds (PhotoCheck / VoiceNoteCheck).
final class ReviewerCaptureQualityTests: XCTestCase {
    // The AR-frame path (PhotoSaver.captureFromAR -> CIContext JPEG) writes no EXIF exposure/ISO, so only the pixels
    // decide. A perfectly flat near-black frame (every pixel 5: a black buffer with a range/encoder offset, no detail
    // at all) is classed "dark", and during a room scan dark photos are saved WITHOUT asking (RoomScanScreen
    // takePhotoDuringScan passes allowDark: true). A real dark photo always has some variation; a flat frame has none.
    func testFlatNearBlackFrameWithoutExifIsNotSavedAsARealPhoto() {
        let flat = ImageStats(luma: [UInt8](repeating: 5, count: 64 * 48))
        XCTAssertEqual(PhotoCheck.evaluate(flat, exif: nil), .blank,
                       "a frame with no detail at all (max == min) near black should count as no picture")
    }

    // The voice check skips the silence test when the peak could not be measured (VoiceNoteButton.measure returns a
    // nil peak when a read fails part way, or floatChannelData is nil). A full-length file of digital silence whose
    // samples could not be read is then saved and counted.
    func testUnmeasuredPeakIsNotTreatedAsSound() {
        let r = VoiceNoteCheck.evaluate(fileDurationS: 3.0, heldS: 3.1, peakDB: nil)
        XCTAssertNotEqual(r, .ok(durationS: 3.0), "an unmeasurable file should be rejected or at least not counted silently")
    }
}
