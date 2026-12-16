import CaptureModels
import Foundation
import XCTest
@testable import Capture3D

final class VideoFormatChooserTests: XCTestCase {
    let fourK = VideoFormatOption(widthPx: 3840, heightPx: 2160, fps: 30)
    let big = VideoFormatOption(widthPx: 1920, heightPx: 1440, fps: 30)
    let wide60 = VideoFormatOption(widthPx: 1920, heightPx: 1440, fps: 60)
    let small = VideoFormatOption(widthPx: 1280, heightPx: 720, fps: 30)

    func testPrefers4KAt30WhenOffered() {
        XCTAssertEqual(VideoFormatChooser.choose([big, small, fourK], recommended4K: fourK), fourK)
        // A "4K" recommendation at 60 fps only, or narrower than 3840, is not taken.
        XCTAssertEqual(VideoFormatChooser.choose([big, small], recommended4K: VideoFormatOption(widthPx: 3840, heightPx: 2160, fps: 60)), big)
        XCTAssertEqual(VideoFormatChooser.choose([big, small], recommended4K: VideoFormatOption(widthPx: 2560, heightPx: 1440, fps: 30)), big)
    }

    func testElseLargestAt30ElseLargest() {
        XCTAssertEqual(VideoFormatChooser.choose([small, wide60, big], recommended4K: nil), big)
        XCTAssertEqual(VideoFormatChooser.choose([VideoFormatOption(widthPx: 640, heightPx: 480, fps: 60), wide60],
                                                 recommended4K: nil), wide60)
        XCTAssertNil(VideoFormatChooser.choose([], recommended4K: nil))
        XCTAssertEqual(VideoFormatChooser.requested, VideoFormat(widthPx: 3840, heightPx: 2160, fps: 30))
    }

    func testDescribeNeverClaims4KBelow3840() {
        XCTAssertEqual(VideoFormatChooser.describe(big), "1920 x 1440, 30 fps")
        XCTAssertFalse(VideoFormatChooser.describe(VideoFormatOption(widthPx: 3839, heightPx: 2160, fps: 29.97)).contains("4K"))
        XCTAssertEqual(VideoFormatChooser.describe(VideoFormatOption(widthPx: 1920, heightPx: 1080, fps: 29.97)),
                       "1920 x 1080, 30.0 fps")
        XCTAssertTrue(VideoFormatChooser.describe(fourK).contains("4K"))
    }

    func testBitrate() {
        XCTAssertEqual(VideoFormatChooser.bitrateBps(for: big), 16_000_000)
        XCTAssertEqual(VideoFormatChooser.bitrateBps(for: small), 16_000_000)
        XCTAssertEqual(VideoFormatChooser.bitrateBps(for: fourK), 40_000_000)
    }
}
