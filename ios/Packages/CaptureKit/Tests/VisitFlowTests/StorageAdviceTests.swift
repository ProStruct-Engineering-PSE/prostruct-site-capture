import CaptureCore
import CaptureModels
import XCTest
@testable import VisitFlow

private final class FakeFreeSpace: FreeSpaceSource, @unchecked Sendable {
    var bytes: Int64
    var fails = false
    init(_ bytes: Int64) { self.bytes = bytes }
    func availableBytes() throws -> Int64 {
        if fails { throw CocoaError(.fileReadUnknown) }
        return bytes
    }
}

final class StorageAdviceTests: XCTestCase {
    func testStartVisitWarnsUnder3GBWithPhotoCount() {
        let space = FakeFreeSpace(5_000_000_000)
        let guard_ = StorageGuard(source: space)
        XCTAssertNil(StorageAdvice.startVisitWarning(guard_.startVisitCheck()))
        space.bytes = 2_100_000_000
        let w = StorageAdvice.startVisitWarning(guard_.startVisitCheck())
        // (2.1 GB - 300 MB reserve) / 5 MB per photo = 360 photos.
        XCTAssertEqual(w?.hasPrefix("Only 2.1 GB free on this iPad: about 360 photos fit (a visit should start with 3 GB free)."), true, w ?? "nil")
        XCTAssertTrue(w?.contains("start anyway") ?? false)
    }

    func testBannerAtLowAndCritical() {
        let space = FakeFreeSpace(2_000_000_000)
        let g = StorageGuard(source: space)
        XCTAssertNil(StorageAdvice.banner(g.currentLevel(visitID: nil, projectNumber: nil)))
        space.bytes = 900_000_000
        XCTAssertEqual(StorageAdvice.banner(g.currentLevel(visitID: nil, projectNumber: nil))?.hasPrefix("Less than 1 GB free"), true)
        space.bytes = 200_000_000
        XCTAssertEqual(StorageAdvice.banner(g.currentLevel(visitID: nil, projectNumber: nil))?.hasPrefix("Less than 300 MB free"), true)
        // UX-S17: every message names its limit the same way, and one explanation covers all three.
        for limit in ["3 GB", "1 GB", "300 MB"] { XCTAssertTrue(StorageAdvice.explanation.contains(limit)) }
        XCTAssertTrue(StorageAdvice.blocked(.photo, at: .critical)!.contains("300 MB"))
    }

    func testCriticalBlocksPhotosAndScansButNotNotesOrTypedValues() {
        XCTAssertNil(StorageAdvice.blocked(.photo, at: .low))
        XCTAssertNil(StorageAdvice.blocked(.scan, at: .ok))
        XCTAssertNotNil(StorageAdvice.blocked(.photo, at: .critical))
        XCTAssertNotNil(StorageAdvice.blocked(.scan, at: .critical))
        XCTAssertNil(StorageAdvice.blocked(.voiceNote, at: .critical), "a visit can always be finished")
        XCTAssertNil(StorageAdvice.blocked(.typedValue, at: .critical))
    }

    func testUnknownFreeSpaceNeverStopsAVisit() {
        let space = FakeFreeSpace(0)
        space.fails = true
        let g = StorageGuard(source: space)
        XCTAssertNil(StorageAdvice.startVisitWarning(g.startVisitCheck()))
        XCTAssertNil(StorageAdvice.blocked(.photo, at: g.currentLevel(visitID: nil, projectNumber: nil)))
    }

    func testSizesReadLikeSettings() {
        XCTAssertEqual(StorageAdvice.gigabytes(2_149_000_000), "2.1 GB")
        XCTAssertEqual(StorageAdvice.gigabytes(850_000_000), "850 MB")
    }
}
