import CaptureCore
import CaptureModels
import Foundation
import VisitFlow

/// Everything the screens need from the other modules, as VisitFlow protocols. Built once at launch:
/// `AppDependencies.live()` (AppWiring.swift) uses the real CaptureCore / Checklist / Platform types;
/// `AppDependencies.preview()` uses in-memory stand-ins for SwiftUI previews.
struct AppDependencies {
    /// App container folders.
    struct Paths {
        let root: URL
        var projects: URL { root.appendingPathComponent("Projects", isDirectory: true) }
        var visits: URL { root.appendingPathComponent("Visits", isDirectory: true) }
        var demoFiles: URL { root.appendingPathComponent("DemoServer", isDirectory: true) }
        var engineerRecord: URL { root.appendingPathComponent("engineer.json") }
        var lastUsed: URL { root.appendingPathComponent("last_used.json") }
        var lastCrashReport: URL { root.appendingPathComponent("Logs/last_crash_report.txt") }
        var deviceID: URL { root.appendingPathComponent("install_id.txt") }
    }

    let paths: Paths
    let log: FlowLog
    let tokens: TokenStore
    let records: EngineerRecordStore
    /// The live server for a base URL (CaptureCore's HTTPServerAPI). Nil in previews.
    let liveServer: ((String) -> ServerAPI)?
    let defaultServerURL: String
    let fetcher: FileFetching
    let repository: VisitRepository
    let listing: VisitListing
    let checklists: ChecklistProviding
    let reviewGate: ReviewGating
    let answerRecorder: AnswerRecording
    let uploads: UploadStatusSource
    let corrections: CorrectionStarting
    let location: LocationProviding
    let diagnostics: DiagnosticsSource?
    let lastUsed: LastUsedStore
    let device: Manifest.Device
    /// v2: "Upload video on cellular" for one visit (UploadQueue.allowCellularVideo). Nil in previews.
    var allowCellularVideo: ((String) async throws -> Void)? = nil
    /// Low-storage warnings (CaptureCore StorageGuard on the device's free space). Nil in previews: never warns.
    var storage: StorageChecking? = nil

    static var appVersion: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }
    static var appBuild: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0" }

    static var isDebugBuild: Bool {
        #if DEBUG
        return true
        #else
        return false
        #endif
    }

    /// The server every Release build (TestFlight, App Store) talks to: our server on Render (render.yaml, which
    /// deploys `main`). https only; the engineer can't change it in Release.
    static let releaseServerURL = "https://site-capture-test.onrender.com/v1"

    /// The test server built into this Debug build (project.yml, SC_DEV_SERVER_URL), or nil.
    static var builtInDevServerURL: String? {
        guard isDebugBuild, let s = Bundle.main.object(forInfoDictionaryKey: "SCDevServerURL") as? String, !s.isEmpty else { return nil }
        return s
    }

    /// Test builds only: `-screenshotMode` hides the test-build bar and the server picker, so screenshots show what
    /// an engineer sees in the real app (still with the made-up demo projects). Always false in Release builds.
    static var screenshotMode: Bool {
        #if DEBUG
        return ProcessInfo.processInfo.arguments.contains("-screenshotMode")
        #else
        return false
        #endif
    }

    /// A random per-install ID (not a hardware ID), kept in the app container.
    static func installID(at url: URL) -> String {
        if let s = try? String(contentsOf: url, encoding: .utf8), !s.isEmpty { return s }
        let id = UUID().uuidString
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? id.write(to: url, atomically: true, encoding: .utf8)
        return id
    }
}

/// In-memory stand-ins, for previews and for running screens without the other modules.
final class PreviewVisitStore: VisitListing, CorrectionStarting {
    let repo = MemoryVisitRepository()
    func visitIDs() throws -> [String] { Array(repo.writers.keys) }
    func startCorrection(from visitID: String, newVisitID: String) throws -> VisitWriter {
        var d = try repo.open(visitID: visitID).draft
        d.visitID = newVisitID; d.replaces = visitID; d.state = .inProgress; d.endedAt = nil
        return try repo.create(d)
    }
}

struct NoLocation: LocationProviding {
    func currentFix() async -> GPSFix? { nil }
}

extension AppDependencies {
    static func preview() -> AppDependencies {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("SiteCapturePreview")
        let store = PreviewVisitStore()
        return AppDependencies(
            paths: Paths(root: root), log: MemoryFlowLog(), tokens: MemoryTokenStore(),
            records: MemoryEngineerRecordStore(), liveServer: nil, defaultServerURL: "https://example.invalid",
            fetcher: LocalFileFetcher(), repository: store.repo, listing: store,
            checklists: DemoChecklistProvider(), reviewGate: BasicReviewGate(), answerRecorder: AnswerOnlyRecorder(),
            uploads: MemoryUploadStatus(), corrections: store, location: NoLocation(), diagnostics: nil,
            lastUsed: MemoryLastUsedStore(),
            device: Manifest.Device(model: "Preview", osVersion: "17.0", appVersion: appVersion, appBuild: appBuild))
    }
}
