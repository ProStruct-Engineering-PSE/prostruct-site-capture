import CaptureModels
import Foundation
import XCTest
@testable import VisitFlow

/// C-02b Automatic project download and the "newer drawings" warning. Made-up demo projects only.
final class ProjectAutoSyncTests: XCTestCase {
    struct Setup {
        let api: FakeServerAPI
        let cache: ProjectCache
        let downloader: ProjectDownloader
        let log: MemoryFlowLog
        func sync(free: Int64? = nil) -> ProjectAutoSync {
            ProjectAutoSync(api: api, cache: cache, downloader: downloader, log: log, freeBytes: { free })
        }
    }

    func make() -> Setup {
        let dir = tempDir()
        let api = FakeServerAPI(dir: dir.appendingPathComponent("server"))
        let cache = ProjectCache(root: dir.appendingPathComponent("Projects"))
        let log = MemoryFlowLog()
        // Hub's "last changed" time for every file, as the real server sends it.
        api.editDetail = { d in for i in d.files.indices { d.files[i].updatedAt = "2026-12-01T10:00:00Z" } }
        return Setup(api: api, cache: cache, downloader: ProjectDownloader(api: api, cache: cache, fetcher: LocalFileFetcher(), log: log),
                     log: log)
    }

    func testDownloadsEveryProjectWithAJobTypeAndLeavesTheRestForTheEngineer() async throws {
        let s = make()
        let reportRun = await s.sync().run(downloadsAllowed: true)
        let report = try XCTUnwrap(reportRun)
        XCTAssertEqual(report.downloaded, ["0000000001", "0000000002"])
        XCTAssertEqual(report.needsJobType, ["0000000003", "0000000004"], "the checklist depends on the job type")
        XCTAssertEqual(s.cache.status("0000000001"), .ready)
        XCTAssertEqual(s.cache.status("0000000002"), .ready)
        XCTAssertEqual(s.cache.status("0000000003"), .notDownloaded)
        XCTAssertEqual(s.cache.entry("0000000001")?.files.first?.updatedAt, "2026-12-01T10:00:00Z")
        XCTAssertNil(s.cache.entry("0000000001")?.lastUpdate, "a first download is not an update")
        XCTAssertEqual(s.log.forbiddenFieldsLogged, [])

        // A second run with nothing new fetches nothing.
        let calls = s.api.fileCalls.count
        let againRun = await s.sync().run(downloadsAllowed: true)
        let again = try XCTUnwrap(againRun)
        XCTAssertEqual(again.downloaded + again.updated, [])
        XCTAssertEqual(s.api.fileCalls.count, calls)
    }

    func testOnMobileDataItOnlySaysUpdateAvailableThenWiFiFetchesOnlyTheChangedDrawing() async throws {
        let s = make()
        try await s.downloader.download(projectNumber: "0000000001", jobType: .remodel)
        XCTAssertEqual(s.api.fileCalls, ["0000000001/F1", "0000000001/F2"])
        // The office uploads a new version of F1 in Design Hub.
        s.api.editDetail = { d in
            for i in d.files.indices { d.files[i].updatedAt = d.files[i].fileID == "F1" ? "2026-12-18T09:00:00Z" : "2026-12-01T10:00:00Z" }
        }
        let mobileRun = await s.sync().run(downloadsAllowed: false)
        let mobile = try XCTUnwrap(mobileRun)
        XCTAssertEqual(mobile.updateAvailable, ["0000000001"])
        XCTAssertEqual(s.api.fileCalls, ["0000000001/F1", "0000000001/F2"], "nothing downloaded on mobile data")
        XCTAssertEqual(s.cache.status("0000000001"), .updateAvailable("1 updated"))
        XCTAssertEqual(s.cache.status("0000000001").label, "Update available: 1 updated")
        XCTAssertTrue(s.cache.status("0000000001").isReady, "the old drawings still work offline")

        let wifiRun = await s.sync().run(downloadsAllowed: true)
        let wifi = try XCTUnwrap(wifiRun)
        XCTAssertEqual(wifi.updated, ["0000000001"])
        XCTAssertEqual(s.api.fileCalls.filter { $0.hasPrefix("0000000001/") },
                       ["0000000001/F1", "0000000001/F2", "0000000001/F1"], "only the changed drawing is fetched again")
        XCTAssertEqual(wifi.downloaded, ["0000000002"], "and the project not on the device yet is downloaded")
        XCTAssertEqual(s.cache.status("0000000001"), .ready)
        let update = try XCTUnwrap(s.cache.entry("0000000001")?.lastUpdate)
        XCTAssertEqual(update.changes.changed, ["Existing floor plan (made up).pdf"])
        XCTAssertFalse(update.seen)
        s.cache.markUpdateSeen("0000000001")
        XCTAssertEqual(s.cache.entry("0000000001")?.lastUpdate?.seen, true)
        XCTAssertNotNil(s.cache.fileURL("0000000001", try XCTUnwrap(s.cache.entry("0000000001")?.files.last)),
                        "the unchanged drawing was copied over")
    }

    func testNewAndRemovedDrawingsAreNamed() async throws {
        let s = make()
        s.api.editDetail = { d in d.files.removeAll { $0.fileID == "F2" } }
        try await s.downloader.download(projectNumber: "0000000001", jobType: .remodel)
        s.api.editDetail = { d in d.files.removeAll { $0.fileID == "F1" } }
        let c = DrawingChanges.between(try XCTUnwrap(s.cache.entry("0000000001")),
                                       try await s.api.project("0000000001").files)
        XCTAssertEqual(c.added, ["Old permit (made up).pdf"])
        XCTAssertEqual(c.removed, ["Existing floor plan (made up).pdf"])
        XCTAssertEqual(c.summary, "1 new drawing, 1 removed")
    }

    func testAFailedDownloadCarriesOnWhereItStopped() async throws {
        let s = make()
        s.api.failChecklist = Offline()
        do { try await s.downloader.download(projectNumber: "0000000002", jobType: .adu); XCTFail("should fail") } catch {}
        XCTAssertEqual(s.api.fileCalls, ["0000000002/F1", "0000000002/F2"])
        XCTAssertEqual(s.cache.status("0000000002"), .notDownloaded)
        s.api.failChecklist = nil
        try await s.downloader.download(projectNumber: "0000000002", jobType: .adu)
        XCTAssertEqual(s.api.fileCalls, ["0000000002/F1", "0000000002/F2"], "both drawings came from the first try")
        XCTAssertEqual(s.cache.status("0000000002"), .ready)
        XCTAssertFalse(FileManager.default.fileExists(atPath: s.cache.resumeFolder("0000000002").path))
    }

    func testFilesThatFailedLastTimeAreTriedAgainButAreNotAnUpdate() async throws {
        let s = make()
        s.api.failFileIDs = ["F2"]
        try await s.downloader.download(projectNumber: "0000000001", jobType: .remodel)
        XCTAssertEqual(s.cache.status("0000000001"), .readyMissingFiles(1))
        s.api.failFileIDs = []
        let rRun = await s.sync().run(downloadsAllowed: true)
        let r = try XCTUnwrap(rRun)
        XCTAssertEqual(r.updated, [], "a retried file is not 'updated drawings'")
        XCTAssertEqual(s.cache.status("0000000001"), .ready)
        XCTAssertNil(s.cache.entry("0000000001")?.lastUpdate)
    }

    func testLowStorageSkipsTheDownload() async throws {
        let s = make()
        let rRun = await s.sync(free: 1024 * 1024 * 1024).run(downloadsAllowed: true)
        let r = try XCTUnwrap(rRun)
        XCTAssertEqual(r.noRoom, ["0000000001", "0000000002"])
        XCTAssertEqual(s.api.fileCalls, [])
    }

    func testOfflineDoesNothing() async {
        let s = make()
        s.api.failProjects = Offline()
        let r = await s.sync().run(downloadsAllowed: true)
        XCTAssertNil(r)
    }

    func testDownloadsFromBeforeVersionsAreNotFlaggedAndAreFetchedAgainNotReused() {
        let old = CachedProject(projectNumber: "0000000001", address: "A", jobType: .remodel, checklistJobType: .remodel,
                                scopeSummary: "", downloadedAt: "2026-12-01T00:00:00Z",
                                files: [CachedFile(fileID: "F1", label: "F1", kind: "permit", contentType: "application/pdf",
                                                   relativePath: "files/F1.pdf")],
                                questions: .none, fableStatus: .standin)
        let latest = [ProjectFile(fileID: "F1", kind: "permit", bytes: 2000, contentType: "application/pdf", label: "F1",
                                  updatedAt: "2026-12-18T00:00:00Z")]
        XCTAssertTrue(DrawingChanges.between(old, latest).isEmpty, "unknown is not 'updated'")
        XCTAssertNil(DrawingChanges.sameVersion(bytes: nil, updatedAt: nil, as: latest[0]), "and not re-used either")
    }
}
