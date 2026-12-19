import CaptureModels
import Foundation
import XCTest
@testable import VisitFlow

/// A fixed clock for tests.
final class TestClock: @unchecked Sendable {
    var now: Date
    init(_ iso: String = "2026-12-18T17:00:00Z") { now = Timestamps.date(iso)! }
    func advance(_ s: TimeInterval) { now = now.addingTimeInterval(s) }
}

func tempDir(_ name: String = #function) -> URL {
    let u = FileManager.default.temporaryDirectory
        .appendingPathComponent("visitflow-tests-\(UUID().uuidString)-\(name.filter(\.isLetter))")
    try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
    return u
}

/// The repo's samples folder, found from this file's path.
var samplesDir: URL {
    URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("samples")
}

/// A server that fails or answers as told. Counts calls.
final class FakeServerAPI: ServerAPI, @unchecked Sendable {
    var inner: DemoServerAPI
    var failProjects: Error?
    var failChecklist: Error?
    var failFileIDs: Set<String> = []
    var failRefresh: Error?
    var refreshCalls = 0
    var questionsOverride: JSONValue??
    /// Changes Hub's file list for a project (new, changed or removed drawings).
    var editDetail: ((inout ProjectDetail) -> Void)?
    /// Hub's stage per project ("finished"), for "Download all".
    var stageOverride: [String: String] = [:]
    /// Files fetched, in order, as "project number/file ID".
    var fileCalls: [String] = []
    /// `now`: the test's clock, so the sessions it hands out match the time the test pretends it is.
    init(dir: URL, now: @escaping () -> Date = Date.init) { inner = DemoServerAPI(fileDirectory: dir, now: now) }
    func sendCode(email: String) async throws { try await inner.sendCode(email: email) }
    func verifyCode(email: String, code: String, deviceID: String) async throws -> SessionTokens {
        try await inner.verifyCode(email: email, code: code, deviceID: deviceID)
    }
    func refresh(refreshToken: String) async throws -> SessionTokens {
        refreshCalls += 1
        if let e = failRefresh { throw e }
        return try await inner.refresh(refreshToken: refreshToken)
    }
    func projects() async throws -> [ProjectSummary] {
        if let e = failProjects { throw e }
        return try await inner.projects().map { p in var p = p; p.stage = stageOverride[p.projectNumber] ?? p.stage; return p }
    }
    func project(_ projectNumber: String) async throws -> ProjectDetail {
        if let e = failProjects { throw e }
        var d = try await inner.project(projectNumber)
        editDetail?(&d)
        return d
    }
    func fileDownloadURL(projectNumber: String, fileID: String) async throws -> URL {
        fileCalls.append("\(projectNumber)/\(fileID)")
        if failFileIDs.contains(fileID) { throw ServerError(code: .hubFileUnavailable) }
        return try await inner.fileDownloadURL(projectNumber: projectNumber, fileID: fileID)
    }
    func checklist(projectNumber: String, jobType: JobType) async throws -> ChecklistResponse {
        if let e = failChecklist { throw e }
        var c = try await inner.checklist(projectNumber: projectNumber, jobType: jobType)
        if let q = questionsOverride { c.questions = q }
        return c
    }
}

struct Offline: Error {}

func makeTokens(accessIn: TimeInterval, refreshIn: TimeInterval, now: Date) -> SessionTokens {
    let json: JSONValue = .object([
        "access_token": .string("a"), "access_expires_at": .string(Timestamps.string(now.addingTimeInterval(accessIn))),
        "refresh_token": .string("demo-refresh-1"),
        "refresh_expires_at": .string(Timestamps.string(now.addingTimeInterval(refreshIn))),
        "engineer": .object(["engineer_id": .string("ENG-0007"), "name": .string("Sample Engineer (fictional)")]),
    ])
    return try! JSONDecoder().decode(SessionTokens.self, from: JSONEncoder().encode(json))
}
