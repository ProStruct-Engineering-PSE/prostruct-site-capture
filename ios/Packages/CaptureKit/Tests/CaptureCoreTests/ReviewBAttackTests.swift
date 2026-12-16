import CaptureModels
import Foundation
import XCTest
@testable import CaptureCore

// Independent Part B review: failing tests (not fixed here).
final class ReviewBAttackTests: XCTestCase {
    /// The server's scrubber splits camelCase names ("clientName" -> client, name; "deviceLat" -> device, lat); the
    /// app's does not, so a camelCase GPS or client-name field reaches disk and the server as a plain number/string.
    func testReviewB_camelCaseSensitiveKeysAreDropped() {
        let out = LogScrubber.scrub(fields: [
            "deviceLat": .number(37.774912), "deviceLon": .number(-122.419416), "gpsFix": .number(37.774912),
            "clientName": .string("Pat Example"), "fileURL": .string("x"),
        ])
        XCTAssertEqual(Set(out.keys), [], "kept: \(out.keys.sorted())")
    }

    /// NSRegularExpression's `$` also matches before a final newline, so "0000000001\n" counts as a project number
    /// (and as a folder name in ProjectCache) and "V20261218-K7Q2M9XA\n" as a visit ID. The server's rule refuses both.
    func testReviewB_identifierChecksRefuseATrailingNewline() {
        XCTAssertFalse(Identifiers.isProjectNumber("0000000001\n"))
        XCTAssertFalse(Identifiers.isVisitID("V20261218-K7Q2M9XA\n"))
        XCTAssertFalse(Identifiers.isEngineerID("ENG-0007\n"))
    }
}
