import CaptureModels
import Foundation
import XCTest
@testable import VisitFlow

let testDevice = Manifest.Device(model: "iPhone (test)", osVersion: "18.0", appVersion: "0.1.0", appBuild: "1")
let testEngineer = EngineerRef(engineerID: "ENG-0007", name: "Sample Engineer (fictional)")
let signedInTest = SignedInEngineer(engineer: testEngineer, email: "e@x.co", server: .demo,
                                    signedInAt: "2026-12-18T17:00:00Z")

final class VisitStartTests: XCTestCase {
    func downloadedCache() async throws -> ProjectCache {
        let dir = tempDir()
        let cache = ProjectCache(root: dir.appendingPathComponent("Projects"))
        try await ProjectDownloader(api: DemoServerAPI(fileDirectory: dir), cache: cache, fetcher: LocalFileFetcher())
            .download(projectNumber: "0000000001", jobType: .remodel)
        return cache
    }

    func testStartFromDownloadedProjectOffline() async throws {
        let cache = try await downloadedCache()
        let log = MemoryFlowLog()
        let starter = VisitStarter(cache: cache, checklists: DemoChecklistProvider(), device: testDevice,
                                   standins: ["hub_auth"], log: log)
        XCTAssertEqual(starter.suggestedJobType(for: "0000000001"), .remodel)
        let repo = MemoryVisitRepository()
        let w = try starter.start(origin: .project(projectNumber: "0000000001"), jobType: .remodel,
                                  signedIn: signedInTest, repository: repo, now: TestClock().now)
        let d = w.draft
        XCTAssertTrue(Identifiers.isVisitID(d.visitID))
        XCTAssertEqual(d.project.projectNumber, "0000000001")
        XCTAssertEqual(d.startedAt, "2026-12-18T17:00:00Z")
        XCTAssertEqual(d.fable.status, .standin)
        XCTAssertEqual(d.questions?.questionSetID, "QS-0000000001-001")
        let qItems = d.checklist.filter { $0.source == .planGen }
        XCTAssertEqual(qItems.count, 5)
        XCTAssertEqual(Set(qItems.compactMap(\.questionKey)), Set(d.questions!.siteVisitQuestions.map(\.key)))
        XCTAssertTrue(qItems.allSatisfy(\.required))
        XCTAssertTrue(d.checklist.first { $0.id == "RF-3" }!.requiredIfPresent)
        XCTAssertEqual(d.standinsActive, ["fable_checklist", "hub_auth"])
        XCTAssertEqual(log.names, [.visitStarted])
        XCTAssertEqual(log.forbiddenFieldsLogged, [])
    }

    func testChangedJobTypeUsesBundledListAndKeepsQuestions() async throws {
        let cache = try await downloadedCache()
        let starter = VisitStarter(cache: cache, checklists: DemoChecklistProvider(), device: testDevice, standins: [])
        let d = try starter.makeDraft(origin: .project(projectNumber: "0000000001"), jobType: .addition,
                                      engineer: testEngineer, visitID: "V20261218-K7Q2M9XA", now: Date())
        XCTAssertEqual(d.project.jobType, .addition)
        XCTAssertTrue(d.checklist.contains { $0.id == "ADD-1" })
        XCTAssertFalse(d.checklist.contains { $0.id == "RMV-1" })
        XCTAssertEqual(d.checklist.filter { $0.source == .planGen }.count, 5, "questions are never dropped")
        XCTAssertEqual(d.fable.status, .failed)
    }

    func testStartFromAddressWithNoProjectThenLink() throws {
        let starter = VisitStarter(cache: ProjectCache(root: tempDir()), checklists: DemoChecklistProvider(),
                                   device: testDevice, standins: [])
        XCTAssertThrowsError(try starter.makeDraft(origin: .address(" 12 "), jobType: .adu, engineer: testEngineer,
                                                   visitID: "V20261218-K7Q2M9XA", now: Date())) {
            XCTAssertEqual($0 as? VisitStartError, .addressTooShort)
        }
        let repo = MemoryVisitRepository()
        XCTAssertThrowsError(try starter.start(origin: .address("1 Made Up Road"), jobType: .adu, signedIn: nil,
                                               repository: repo)) {
            XCTAssertEqual($0 as? VisitStartError, .notSignedIn)
        }
        let w = try starter.start(origin: .address("1 Made Up Road, Nowhere (made up)"), jobType: .adu,
                                  signedIn: signedInTest, repository: repo)
        XCTAssertNil(w.draft.project.projectNumber)
        XCTAssertNil(w.draft.questions)
        XCTAssertEqual(ProjectLink.uploadBlocker(w.draft), .visitNotLinked)
        XCTAssertThrowsError(try ProjectLink.link(w, projectNumber: "123"))
        let log = MemoryFlowLog()
        try ProjectLink.link(w, projectNumber: "0000 000 002", log: log)
        XCTAssertEqual(w.draft.project.projectNumber, "0000000002")
        XCTAssertNil(ProjectLink.uploadBlocker(w.draft))
        XCTAssertEqual(log.names, [.visitLinked])
        XCTAssertNotNil(try repo.open(visitID: w.draft.visitID))
    }

    func testNotDownloadedProjectStillStarts() throws {
        let starter = VisitStarter(cache: ProjectCache(root: tempDir()), checklists: DemoChecklistProvider(),
                                   device: testDevice, standins: [])
        let d = try starter.makeDraft(origin: .project(projectNumber: "0000000002"), jobType: .adu,
                                      engineer: testEngineer, visitID: "V20261218-K7Q2M9XA", now: Date(),
                                      projectAddress: "22 Sample Avenue (made up)")
        XCTAssertEqual(d.project.address, "22 Sample Avenue (made up)")
        XCTAssertNil(d.questions)
    }
}
