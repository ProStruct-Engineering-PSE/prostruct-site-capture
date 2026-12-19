import CaptureModels
import Foundation
import XCTest
@testable import VisitFlow

final class ProjectDownloadTests: XCTestCase {
    func testDownloadMakesProjectReadyOffline() async throws {
        let dir = tempDir()
        let api = FakeServerAPI(dir: dir.appendingPathComponent("server"))
        let cache = ProjectCache(root: dir.appendingPathComponent("Projects"))
        let log = MemoryFlowLog()
        let d = ProjectDownloader(api: api, cache: cache, fetcher: LocalFileFetcher(), log: log)
        XCTAssertEqual(cache.status("0000000001"), .notDownloaded)
        var seen: [Int] = []
        let entry = try await d.download(projectNumber: "0000000001", jobType: .remodel) { seen.append($0.percent) }
        XCTAssertEqual(seen.last, 100)
        XCTAssertEqual(entry.files.count, 2)
        XCTAssertEqual(entry.questions, .loaded(count: 5))
        XCTAssertEqual(entry.fableStatus, .standin)
        XCTAssertEqual(cache.status("0000000001"), .ready)
        XCTAssertEqual(cache.status("0000000001").label, "Ready offline")

        // Everything below reads the cache only: the server can be gone.
        api.failProjects = Offline()
        XCTAssertEqual(cache.detail("0000000001")?.address, "100 Example Street, Sampletown, CA (made up)")
        XCTAssertEqual(cache.questions("0000000001")?.questionSetID, "QS-0000000001-001")
        let file = try XCTUnwrap(cache.entry("0000000001")?.files.first)
        let url = try XCTUnwrap(cache.fileURL("0000000001", file))
        XCTAssertTrue(file.isPDF)
        XCTAssertTrue(try Data(contentsOf: url).starts(with: Data("%PDF-1.4".utf8)))
        XCTAssertEqual(log.names, [.projectDownloadStarted, .checklistQuestionsLoaded, .projectDownloadDone])
        XCTAssertEqual(log.forbiddenFieldsLogged, [])

        let list = ProjectListModel(api: api, cache: cache)
        await list.refresh()
        XCTAssertTrue(list.isOffline)
        XCTAssertEqual(list.message, ProjectListModel.offlineMessage)
        XCTAssertEqual(list.rows.map(\.projectNumber), ["0000000001"])
        XCTAssertEqual(list.rows.first?.offline, .ready)
    }

    func testMissingFileStillReadyAndFailedChecklistKeepsOldDownload() async throws {
        let dir = tempDir()
        let api = FakeServerAPI(dir: dir.appendingPathComponent("server"))
        let cache = ProjectCache(root: dir.appendingPathComponent("Projects"))
        let d = ProjectDownloader(api: api, cache: cache, fetcher: LocalFileFetcher())
        api.failFileIDs = ["F2"]
        try await d.download(projectNumber: "0000000002", jobType: .adu)
        XCTAssertEqual(cache.status("0000000002"), .readyMissingFiles(1))
        XCTAssertEqual(cache.status("0000000002").label, "Ready offline (1 drawing missing)")
        XCTAssertEqual(cache.entry("0000000002")?.questions, QuestionsStatus.none)

        api.failChecklist = Offline()
        do {
            try await d.download(projectNumber: "0000000002", jobType: .adu)
            XCTFail("should throw")
        } catch {}
        XCTAssertEqual(cache.status("0000000002"), .readyMissingFiles(1), "the earlier download is untouched")
        XCTAssertFalse(FileManager.default.fileExists(atPath: cache.partialFolder("0000000002").path))
    }

    func testUnreadableQuestionsAreReportedNotGuessed() async throws {
        let dir = tempDir()
        let api = FakeServerAPI(dir: dir)
        api.questionsOverride = .some(.object(["format": .string("site-questions"), "format_version": .string("9.0")]))
        let cache = ProjectCache(root: dir.appendingPathComponent("Projects"))
        let log = MemoryFlowLog()
        let e = try await ProjectDownloader(api: api, cache: cache, fetcher: LocalFileFetcher(), log: log)
            .download(projectNumber: "0000000001", jobType: .remodel)
        XCTAssertEqual(e.questions, .unreadable(.checklistQuestionsFormat))
        XCTAssertNil(cache.questions("0000000001"))
        XCTAssertTrue(log.names.contains(.checklistQuestionsUnavailable))
    }

    func testOnlineListMergesCacheStatus() async throws {
        let dir = tempDir()
        let api = FakeServerAPI(dir: dir)
        let cache = ProjectCache(root: dir.appendingPathComponent("Projects"))
        try await ProjectDownloader(api: api, cache: cache, fetcher: LocalFileFetcher())
            .download(projectNumber: "0000000003", jobType: .garageConversion)
        let list = ProjectListModel(api: api, cache: cache)
        await list.refresh()
        XCTAssertFalse(list.isOffline)
        XCTAssertEqual(list.rows.count, 4)
        XCTAssertEqual(list.rows.first { $0.projectNumber == "0000000003" }?.offline, .ready)
        // A kind of project with no checklist yet: named in the list, with a plain note; set-up kinds have no note.
        let deck = list.rows.first { $0.projectNumber == "0000000004" }
        XCTAssertEqual(deck?.typeLine, "Deck/Patio/Porch")
        XCTAssertEqual(deck?.supportNote?.hasPrefix("Site Capture isn't set up for \"Deck/Patio/Porch\" projects yet."), true)
        XCTAssertEqual(list.rows.first { $0.projectNumber == "0000000001" }?.typeLine, "Remodel")
        XCTAssertNil(list.rows.first { $0.projectNumber == "0000000001" }?.supportNote)
        XCTAssertEqual(list.rows.first { $0.projectNumber == "0000000003" }?.typeLine, "Job type not set")
        XCTAssertEqual(list.rows.first { $0.projectNumber == "0000000001" }?.offline, .notDownloaded)
        XCTAssertNil(list.rows.first { $0.projectNumber == "0000000003" }?.jobType, "engineer must choose")
        try cache.remove("0000000003")
        XCTAssertEqual(cache.status("0000000003"), .notDownloaded)
    }

    func testSessionExpiredListMessage() async {
        let dir = tempDir()
        let api = FakeServerAPI(dir: dir)
        api.failProjects = ServerError(code: .authSessionExpired)
        let list = ProjectListModel(api: api, cache: ProjectCache(root: dir))
        await list.refresh()
        XCTAssertEqual(list.message, "Sign in again to see new projects. Downloaded projects still work.")
    }
}

final class DemoServerTests: XCTestCase {
    func testDemoQuestionsMatchUtsavsSample() throws {
        let sample = try Data(contentsOf: samplesDir.appendingPathComponent("site_questions_SAMPLE_v2.json"))
        let a = try JSONDecoder().decode(JSONValue.self, from: sample)
        let b = try JSONDecoder().decode(JSONValue.self, from: Data(DemoData.sampleQuestionsJSON.utf8))
        XCTAssertEqual(a, b)
    }

    func testDemoProjectsAreLabelledMadeUp() async throws {
        let api = DemoServerAPI(fileDirectory: tempDir())
        for p in try await api.projects() {
            XCTAssertTrue(p.address.contains("(made up)"))
            XCTAssertTrue(Identifiers.isProjectNumber(p.projectNumber))
        }
        XCTAssertTrue(Identifiers.isEngineerID(DemoServerAPI.engineer.engineerID))
        do { _ = try await api.project("9999999999"); XCTFail() } catch let e as ServerError {
            XCTAssertEqual(e.code, .hubProjectNotFound)
        }
    }

    func testDemoChecklist() async throws {
        let api = DemoServerAPI(fileDirectory: tempDir())
        let c = try await api.checklist(projectNumber: "0000000001", jobType: .remodel)
        XCTAssertEqual(c.fable.status, .standin)
        XCTAssertEqual(c.questionSetID, "QS-0000000001-001")
        XCTAssertEqual(c.items.filter { $0.source == .planGen }.count, 5)
        XCTAssertTrue(c.items.contains { $0.id == "ARR-1" && $0.required })
        XCTAssertTrue(c.items.contains { $0.id == "RMV-1" })
        let c2 = try await api.checklist(projectNumber: "0000000002", jobType: .adu)
        XCTAssertNil(c2.questions ?? nil)
        XCTAssertTrue(c2.items.contains { $0.id == "ADU-1" })
        XCTAssertEqual(DemoServerAPI.standardEntries(for: .remodel).filter(\.requiredIfPresent).map(\.id), ["RF-3", "ST-3", "REM-4"])
    }

    func testProjectTypeAdviceAndOlderServerAnswers() throws {
        XCTAssertNil(ProjectTypeAdvice.note(hubProjectType: "ADU", support: "set_up"))
        XCTAssertNil(ProjectTypeAdvice.note(hubProjectType: nil, support: nil), "older server: no note")
        XCTAssertNil(ProjectTypeAdvice.note(hubProjectType: "", support: "unknown"))
        XCTAssertEqual(ProjectTypeAdvice.note(hubProjectType: "", support: "not_set_up")?
            .hasPrefix("Site Capture isn't set up for this kind of project yet."), true)
        XCTAssertEqual(ProjectTypeAdvice.typeLine(jobType: .adu, hubProjectType: "Deck/Patio/Porch"), "ADU")
        // A server that doesn't send the two new fields still decodes.
        let old = #"{"project_number":"0000000009","address":"1 Made Up Road","job_type":null,"job_type_source":"unknown","scope_summary":""}"#
        let p = try JSONDecoder().decode(ProjectSummary.self, from: Data(old.utf8))
        XCTAssertNil(p.hubProjectType)
        XCTAssertNil(p.siteCaptureSupport)
    }
}
