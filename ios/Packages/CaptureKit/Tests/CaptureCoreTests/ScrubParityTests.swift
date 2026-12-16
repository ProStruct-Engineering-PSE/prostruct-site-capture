import CaptureModels
import Foundation
import XCTest
@testable import CaptureCore

/// The app's and the server's log scrubbers give the same results on the same cases
/// (shared/logging/scrub-cases.json; the server test `log scrubber matches shared/logging/scrub-cases.json` reads it too).
final class ScrubParityTests: XCTestCase {
    private struct Cases: Decodable {
        struct Text: Decodable { let `in`: String; let out: String }
        let denied_keys: [String]
        let kept_keys: [String]
        let text: [Text]
    }

    private func cases() throws -> Cases {
        let url = repoRoot.appendingPathComponent("shared/logging/scrub-cases.json")
        return try JSONDecoder().decode(Cases.self, from: Data(contentsOf: url))
    }

    func testSharedCasesDeniedAndKeptKeys() throws {
        let c = try cases()
        for k in c.denied_keys { XCTAssertTrue(LogScrubber.isDenied(k), "should be dropped: \(k)") }
        for k in c.kept_keys { XCTAssertFalse(LogScrubber.isDenied(k), "should be kept: \(k)") }
    }

    func testSharedCasesTextMasks() throws {
        for t in try cases().text { XCTAssertEqual(LogScrubber.scrub(t.in), t.out) }
    }

    func testCamelCaseSplit() {
        XCTAssertEqual(LogScrubber.nameParts("fileURLString"), ["file", "url", "string"])
        XCTAssertEqual(LogScrubber.nameParts("deviceLat"), ["device", "lat"])
        XCTAssertEqual(LogScrubber.nameParts("home_address"), ["home", "address"])
    }

    /// On a case-insensitive disk (APFS) "MANIFEST.json" is manifest.json and ".TMP" is .tmp.
    func testRelativePathRefusesManifestAndTmpInAnyCase() {
        for p in ["MANIFEST.json", "Manifest.json", "manifest.JSON", ".TMP/x.jpg", "photos/.Tmp/a.jpg"] {
            XCTAssertFalse(RelativePath.isValid(p), p)
        }
        XCTAssertTrue(RelativePath.isValid("photos/IMG_001.jpg"))
    }
}
