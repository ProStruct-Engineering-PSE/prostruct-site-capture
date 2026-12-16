import CaptureCore
import CaptureModels
import Foundation
import XCTest
@testable import VisitFlow

/// B6 app security review, screen-logic half (docs/SECURITY_REVIEW.md, section "App"). Each test failed before its fix.
final class AppSecurityReviewFlowTests: XCTestCase {
    var root: URL!
    override func setUp() { root = tempDir() }
    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    // MARK: AS-5 a project number from the server never becomes a path outside the project cache

    func testAS5_aProjectNumberThatIsNotTenDigitsIsNeverWrittenOrDeleted() async throws {
        let api = FakeServerAPI(dir: root.appendingPathComponent("server"))
        let cache = ProjectCache(root: root.appendingPathComponent("SiteCapture/Projects"))
        // Something that must survive: the visits folder next to the project cache.
        let visits = root.appendingPathComponent("SiteCapture/Visits")
        try FileManager.default.createDirectory(at: visits, withIntermediateDirectories: true)
        try Data("keep".utf8).write(to: visits.appendingPathComponent("keep.txt"))
        let d = ProjectDownloader(api: api, cache: cache, fetcher: LocalFileFetcher())
        for bad in ["..", "../Visits", "0000000001/../..", "", "/tmp/x", "00000000011"] {
            do {
                try await d.download(projectNumber: bad, jobType: .remodel)
                XCTFail("downloaded \(bad.debugDescription)")
            } catch {}
            XCTAssertThrowsError(try cache.remove(bad), bad)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: visits.appendingPathComponent("keep.txt").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("SiteCapture/Visits.partial").path))
        XCTAssertNil(cache.fileURL("..", CachedFile(fileID: "F1", label: "x", kind: "x", contentType: "x",
                                                   relativePath: "Visits/keep.txt")))
    }

    func testAS5_aCachedFilePathCannotLeaveItsProjectFolder() async throws {
        let api = FakeServerAPI(dir: root.appendingPathComponent("server"))
        let cache = ProjectCache(root: root.appendingPathComponent("Projects"))
        try await ProjectDownloader(api: api, cache: cache, fetcher: LocalFileFetcher())
            .download(projectNumber: "0000000001", jobType: .remodel)
        try Data("x".utf8).write(to: root.appendingPathComponent("outside.txt"))
        let evil = CachedFile(fileID: "F9", label: "x", kind: "x", contentType: "x", relativePath: "../../outside.txt")
        XCTAssertNil(cache.fileURL("0000000001", evil))
    }

    // MARK: AS-6 the project cache belongs to the engineer who downloaded it

    func testAS6_anotherEngineerSigningInDoesNotSeeTheFirstEngineersDownloads() async throws {
        let api = FakeServerAPI(dir: root.appendingPathComponent("server"))
        let cache = ProjectCache(root: root.appendingPathComponent("Projects"))
        cache.claim(forEngineer: "ENG-0007")
        try await ProjectDownloader(api: api, cache: cache, fetcher: LocalFileFetcher())
            .download(projectNumber: "0000000001", jobType: .remodel)
        cache.claim(forEngineer: "ENG-0007")
        XCTAssertEqual(cache.status("0000000001"), .ready, "same engineer: kept")
        cache.claim(forEngineer: "ENG-0042")
        XCTAssertEqual(cache.status("0000000001"), .notDownloaded)
        XCTAssertFalse(FileManager.default.fileExists(atPath: cache.folder("0000000001").path), "drawings removed")
        XCTAssertTrue(cache.index().projects.isEmpty)
    }

    // MARK: AS-7 visits recorded by another engineer: not listed, not uploaded under someone else's session

    func testAS7_visitsOfOtherEngineersAreHiddenAndNotUploaded() async throws {
        let store = VisitStore(root: root.appendingPathComponent("Visits"))
        let transport = FakeBucketTransport(bucket: root.appendingPathComponent("bucket"))
        let queue = UploadQueue(store: store, transport: transport)
        let coordinator = UploadCoordinator(store: store, queue: queue, transport: transport)
        let session = try store.create(try flowSampleDraft())
        for path in try flowSampleBinaries() {
            try session.importFile(from: flowRepo().appendingPathComponent("samples/packages/0000000001/V20261218-K7Q2M9XA")
                .appendingPathComponent(path), to: path)
        }
        let owner = session.draft.engineer.engineerID
        try coordinator.writer(for: session).apply(.seal(endedAt: "2026-12-18T18:01:00Z"))
        try await coordinator.queueIfReady(session)

        let listing = StoreListing(store: store)
        XCTAssertEqual(VisitList.rows(listing: listing, repository: listing, source: coordinator, engineerID: owner).count, 1)
        XCTAssertEqual(VisitList.rows(listing: listing, repository: listing, source: coordinator, engineerID: "ENG-0042").count, 0)
        XCTAssertEqual(VisitList.hiddenCount(listing: listing, repository: listing, engineerID: "ENG-0042"), 1)

        // Someone else is signed in: the visit waits (the server would refuse it at finalize and block it for good).
        coordinator.signedInEngineerID = { "ENG-0042" }
        await coordinator.runAll(ignoringBackoff: true)
        XCTAssertEqual(coordinator.phase(for: session.visitID), .savedOnDevice)
        let stored = await transport.stored
        XCTAssertTrue(stored.isEmpty)

        // The engineer who made it signs in again: it goes.
        coordinator.signedInEngineerID = { owner }
        await coordinator.runAll(ignoringBackoff: true)
        XCTAssertEqual(coordinator.phase(for: session.visitID), .uploaded)
    }

    // MARK: AS-8 Release: never the demo server, never plain http, also from a record left by a Debug build

    func testAS8_serverChoiceFollowsTheBuildPolicy() {
        XCTAssertNil(ServerChoice.demo.baseURL(policy: .release, allowDemo: false))
        XCTAssertNil(ServerChoice.live(baseURL: "http://192.168.1.10:8080/v1").baseURL(policy: .release, allowDemo: false))
        XCTAssertNil(ServerChoice.live(baseURL: "file:///var/x").baseURL(policy: .debug, allowDemo: true))
        XCTAssertNil(ServerChoice.live(baseURL: "https://x.invalid/v1?next=evil").baseURL(policy: .release, allowDemo: false))
        XCTAssertEqual(ServerChoice.live(baseURL: " https://api.example.invalid/v1 ").baseURL(policy: .release, allowDemo: false),
                       URL(string: "https://api.example.invalid/v1"))
        XCTAssertNotNil(ServerChoice.live(baseURL: "http://192.168.1.10:8080/v1").baseURL(policy: .debug, allowDemo: true))
        XCTAssertTrue(ServerChoice.demo.isAllowed(policy: .debug, allowDemo: true))
        XCTAssertFalse(ServerChoice.demo.isAllowed(policy: .release, allowDemo: false))
    }

    func testAS8_aSignedInRecordForAServerReleaseRefusesIsSignedOut() throws {
        let now = Date()
        let tokens = MemoryTokenStore(makeTokens(accessIn: 3600, refreshIn: 86400, now: now))
        let records = MemoryEngineerRecordStore(SignedInEngineer(
            engineer: EngineerRef(engineerID: "ENG-0007", name: "Sample Engineer (fictional)"), email: "x@example.invalid",
            server: .live(baseURL: "http://192.168.1.10:8080/v1"), signedInAt: Timestamps.string(now)))
        let keeper = SessionKeeper(tokens: tokens, records: records)
        keeper.enforceServerPolicy(.debug, allowDemo: true)
        XCTAssertNotNil(keeper.signedIn, "Debug: the dev server is fine")
        keeper.enforceServerPolicy(.release, allowDemo: false)
        XCTAssertNil(keeper.signedIn)
        XCTAssertNil(tokens.tokens, "the tokens are gone too: they would otherwise be sent over plain http")
    }

    // MARK: AS-9 project files: only web URLs the policy allows, never a file on this device

    func testAS9_projectFileDownloadsRefuseFileAndPlainHTTPURLs() async throws {
        let secret = root.appendingPathComponent("engineer.json")
        try Data("private".utf8).write(to: secret)
        let inner = CountingFetcher()
        let release = PolicyCheckedFetcher(policy: .release, inner: inner)
        for u in [secret, URL(string: "http://192.168.1.10:8080/v1/_files/x")!, URL(string: "ftp://x.invalid/a")!] {
            do { _ = try await release.fetch(u); XCTFail("fetched \(u)") } catch let e as ServerError {
                XCTAssertEqual(e.code, .hubFileUnavailable)
            }
        }
        let debug = PolicyCheckedFetcher(policy: .debug, inner: inner)
        do { _ = try await debug.fetch(secret); XCTFail("a file URL from the server must never be read") } catch {}
        _ = try await debug.fetch(URL(string: "http://192.168.1.10:8080/v1/_files/x")!)
        _ = try await release.fetch(URL(string: "https://storage.googleapis.com/b/o")!)
        XCTAssertEqual(inner.count, 2)
    }
}

/// The store as the screens' listing and repository (what LiveVisitStore does in the app).
final class StoreListing: VisitListing, VisitRepository {
    let store: VisitStore
    init(store: VisitStore) { self.store = store }
    func visitIDs() throws -> [String] { try store.listVisits().map(\.visitID) }
    func create(_ draft: VisitDraft) throws -> VisitWriter { try store.create(draft) }
    func open(visitID: String) throws -> VisitWriter { try store.open(visitID: visitID) }
}

final class CountingFetcher: FileFetching, @unchecked Sendable {
    var count = 0
    func fetch(_ url: URL) async throws -> Data { count += 1; return Data() }
}

func flowRepo(_ file: String = #filePath) -> URL {
    URL(fileURLWithPath: file).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
}
