import CaptureModels
import Foundation
import XCTest
@testable import VisitFlow

/// Face ID lock rule and "Download all" (finished projects skipped, the summary message). Made-up projects only.
final class AppLockAndDownloadAllTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    func testLocksOnOpenAndAfterAMinuteAwayNotForShortTrips() {
        XCTAssertTrue(AppLockPolicy.shouldLock(enabled: true, signedIn: true, freshStart: true, backgroundedAt: nil, now: t0))
        XCTAssertFalse(AppLockPolicy.shouldLock(enabled: true, signedIn: true, freshStart: false,
                                                backgroundedAt: t0, now: t0.addingTimeInterval(59)), "a quick call")
        XCTAssertTrue(AppLockPolicy.shouldLock(enabled: true, signedIn: true, freshStart: false,
                                               backgroundedAt: t0, now: t0.addingTimeInterval(60)))
        XCTAssertFalse(AppLockPolicy.shouldLock(enabled: true, signedIn: true, freshStart: false, backgroundedAt: nil,
                                                now: t0), "never went to the background (camera, scan, Face ID prompt)")
        XCTAssertFalse(AppLockPolicy.shouldLock(enabled: false, signedIn: true, freshStart: true, backgroundedAt: nil, now: t0))
        XCTAssertFalse(AppLockPolicy.shouldLock(enabled: true, signedIn: false, freshStart: true, backgroundedAt: nil, now: t0),
                       "signing in is not blocked")
    }

    func testFinishedProjectsAreNotDownloadedAndListedLast() async throws {
        let dir = tempDir()
        let api = FakeServerAPI(dir: dir.appendingPathComponent("server"))
        api.stageOverride = ["0000000001": "finished"]
        let cache = ProjectCache(root: dir.appendingPathComponent("Projects"))
        let sync = ProjectAutoSync(api: api, cache: cache,
                                   downloader: ProjectDownloader(api: api, cache: cache, fetcher: LocalFileFetcher()))
        let runResult = await sync.run(downloadsAllowed: true)
        let r = try XCTUnwrap(runResult)
        XCTAssertEqual(r.finished, ["0000000001"])
        XCTAssertEqual(r.downloaded, ["0000000002"])
        XCTAssertEqual(cache.status("0000000001"), .notDownloaded)
        XCTAssertEqual(r.message, "1 project downloaded or updated. 2 need a job type first: open them and pick one. "
                       + "1 finished project was skipped.")

        let list = ProjectListModel(api: api, cache: cache)
        await list.refresh()
        XCTAssertEqual(list.rows.last?.projectNumber, "0000000001")
        XCTAssertEqual(list.rows.last?.isFinished, true)
    }

    func testDownloadAllMessages() {
        var r = AutoSyncReport()
        XCTAssertEqual(r.message, "All your projects are ready offline.")
        r.downloaded = ["1", "2"]; r.updated = ["3"]
        XCTAssertEqual(r.message, "3 projects downloaded or updated. All your projects are ready offline.")
        r.noRoom = ["4"]; r.failed = ["5"]
        XCTAssertEqual(r.message, "3 projects downloaded or updated. 1 skipped: not enough space on this device. "
                       + "1 couldn't download. Try again later.")
    }
}
