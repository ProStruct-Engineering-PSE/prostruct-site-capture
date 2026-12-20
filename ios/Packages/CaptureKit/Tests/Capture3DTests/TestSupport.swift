import CaptureCore
import CaptureModels
import Foundation
import XCTest

/// Repo root, from this file's path (ios/Packages/CaptureKit/Tests/Capture3DTests/...).
let repoRoot: URL = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
/// The made-up v2 sample package (fictional house; every transform invented).
let v2Sample = repoRoot.appendingPathComponent("samples/packages/0000000001/V20261218-M3SH8VD2")

func tempDir(_ name: String = #function) -> URL {
    let u = FileManager.default.temporaryDirectory
        .appendingPathComponent("capture3d-tests-\(UUID().uuidString.prefix(8))-\(name.filter(\.isLetter))")
    try! FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
    return u
}

func loadJSON<T: Decodable>(_ type: T.Type, _ url: URL) throws -> T {
    try JSONDecoder().decode(type, from: Data(contentsOf: url))
}

struct SimulatedCrash: Error {}

/// The real disk, but the process "dies" just before the next rename (every later call fails).
final class CrashBeforeRenameFileSystem: FileSystem, @unchecked Sendable {
    private let real = RealFileSystem()
    private(set) var crashed = false
    private func alive() throws { if crashed { throw SimulatedCrash() } }
    func fileExists(_ url: URL) -> Bool { real.fileExists(url) }
    func isDirectory(_ url: URL) -> Bool { real.isDirectory(url) }
    func createDirectory(_ url: URL) throws { try alive(); try real.createDirectory(url) }
    func contentsOfDirectory(_ url: URL) throws -> [String] { try real.contentsOfDirectory(url) }
    func read(_ url: URL) throws -> Data { try real.read(url) }
    func size(_ url: URL) throws -> Int64 { try real.size(url) }
    func writeAndSync(_ data: Data, to url: URL) throws { try alive(); try real.writeAndSync(data, to: url) }
    func appendAndSync(_ data: Data, to url: URL) throws { try alive(); try real.appendAndSync(data, to: url) }
    func copyAndSync(from source: URL, to destination: URL) throws { try alive(); try real.copyAndSync(from: source, to: destination) }
    func rename(_ source: URL, to destination: URL) throws { crashed = true; throw SimulatedCrash() }
    func remove(_ url: URL) throws { try alive(); try real.remove(url) }
    func truncate(_ url: URL, to length: Int64) throws { try alive(); try real.truncate(url, to: length) }
    func readChunks(_ url: URL, chunkSize: Int, _ body: (Data) throws -> Void) throws {
        try real.readChunks(url, chunkSize: chunkSize, body)
    }
}

/// Run a short Python snippet with the validator module importable; returns stdout (trimmed).
func python(_ code: String) throws -> String {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    p.arguments = ["python3", "-c", "import sys; sys.path.insert(0, '\(repoRoot.path)/tools/validator')\n" + code]
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = pipe
    try p.run()
    let out = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return String(decoding: out, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
}

func assertClose(_ a: Double, _ b: Double, _ tol: Double = 1e-9, _ msg: String = "",
                 file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertEqual(a, b, accuracy: tol, msg, file: file, line: line)
}

func assertMatrix(_ a: [Double], _ b: [Double], _ tol: Double = 1e-9, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertEqual(a.count, 16, file: file, line: line)
    XCTAssertEqual(b.count, 16, file: file, line: line)
    for (x, y) in zip(a, b) { XCTAssertEqual(x, y, accuracy: tol, "\(a) vs \(b)", file: file, line: line) }
}

/// A fresh made-up draft (no real names or places).
func blankDraft(visitID: String = "V20261218-M3SH8VD2") -> VisitDraft {
    VisitDraft(visitID: visitID,
               project: ProjectRef(projectNumber: "0000000001", address: "100 Example Street (fictional)", jobType: .remodel),
               engineer: EngineerRef(engineerID: "ENG-0007", name: "Sample Engineer (fictional)"),
               startedAt: "2026-12-18T17:02:00Z",
               device: Manifest.Device(model: "iPad (test)", osVersion: "18.0", appVersion: "0.2.0", appBuild: "1"),
               standinsActive: [], checklist: [], standardListVersion: "0.1",
               fable: ChecklistFile.Fable(status: .standin, schemaVersion: nil), questions: nil)
}
