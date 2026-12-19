import CaptureCore
import CaptureModels
import Foundation

// C-02b Projects ready before the engineer leaves the office: the app checks every project in the engineer's list
// (when it opens, when the list is refreshed, when Wi-Fi comes back) and
//   - downloads a project that isn't on the device yet, when Design Hub gives its job type (the checklist depends on
//     it; without one, the engineer picks it on the project, as before);
//   - updates a downloaded project whose drawings changed in Hub, fetching only the new and changed files;
//   - when downloads are not allowed (mobile data, or the setting is off), only marks "Update available".
// Projects Hub calls finished (done, cancelled, on hold) are left alone: the engineer can still download one by hand.
// One project at a time; one run at a time. Nothing here starts or changes a visit.

/// What one run did, project numbers per outcome.
public struct AutoSyncReport: Equatable, Sendable {
    public var downloaded: [String] = []
    public var updated: [String] = []
    public var updateAvailable: [String] = []
    /// Not downloaded: Design Hub doesn't give the job type, so the engineer has to pick it.
    public var needsJobType: [String] = []
    public var noRoom: [String] = []
    public var failed: [String] = []
    /// Finished in Design Hub: not downloaded.
    public var finished: [String] = []
    public init() {}

    /// What "Download all" reports when it's done, in plain words.
    public var message: String {
        var parts: [String] = []
        let got = downloaded.count + updated.count
        if got > 0 { parts.append("\(got) project\(got == 1 ? "" : "s") downloaded or updated.") }
        if failed.isEmpty, noRoom.isEmpty, needsJobType.isEmpty {
            parts.append("All your projects are ready offline.")
        }
        if !needsJobType.isEmpty {
            parts.append("\(needsJobType.count) need\(needsJobType.count == 1 ? "s" : "") a job type first: open "
                         + "\(needsJobType.count == 1 ? "it" : "them") and pick one.")
        }
        if !noRoom.isEmpty { parts.append("\(noRoom.count) skipped: not enough space on this device.") }
        if !failed.isEmpty { parts.append("\(failed.count) couldn't download. Try again later.") }
        if !finished.isEmpty {
            parts.append("\(finished.count) finished project\(finished.count == 1 ? " was" : "s were") skipped.")
        }
        return parts.joined(separator: " ")
    }
}

public final class ProjectAutoSync {
    /// Free space to leave on the device after a background download (visits need room for photos and scans).
    public static let keepFree: Int64 = 2 * 1024 * 1024 * 1024

    let api: ServerAPI
    let cache: ProjectCache
    let downloader: ProjectDownloader
    let log: FlowLog
    /// Free bytes on the device now; nil when it can't be read (then downloads go ahead).
    let freeBytes: () -> Int64?
    private let lock = NSLock()
    private var running = false

    public init(api: ServerAPI, cache: ProjectCache, downloader: ProjectDownloader, log: FlowLog = NoFlowLog(),
                freeBytes: @escaping () -> Int64? = { nil }) {
        self.api = api; self.cache = cache; self.downloader = downloader; self.log = log; self.freeBytes = freeBytes
    }

    private func claimRun() -> Bool {
        lock.lock(); defer { lock.unlock() }
        if running { return false }
        running = true
        return true
    }
    private func endRun() { lock.lock(); running = false; lock.unlock() }

    private func hasRoom(for bytes: Int64) -> Bool {
        guard let free = freeBytes() else { return true }
        return free - bytes >= Self.keepFree
    }

    /// Check every project once. `downloadsAllowed`: Wi-Fi and the setting on. `status` reports each project's
    /// progress for the list. nil: another run is going, or the project list couldn't be fetched (offline).
    public func run(downloadsAllowed: Bool,
                    status: @escaping (String, OfflineStatus) -> Void = { _, _ in }) async -> AutoSyncReport? {
        guard claimRun() else { return nil }
        defer { endRun() }
        guard let projects = try? await api.projects() else { return nil }
        var report = AutoSyncReport()
        for p in projects where Identifiers.isProjectNumber(p.projectNumber) {
            let n = p.projectNumber
            if p.isFinished { report.finished.append(n); continue }
            guard let entry = cache.entry(n) else {
                guard downloadsAllowed else { continue }
                guard let jobType = p.jobType else { report.needsJobType.append(n); continue }
                guard let detail = try? await api.project(n) else { report.failed.append(n); continue }
                guard hasRoom(for: detail.files.reduce(0) { $0 + $1.bytes }) else { report.noRoom.append(n); continue }
                if await fetch(n, jobType: jobType, status: status) { report.downloaded.append(n) } else { report.failed.append(n) }
                continue
            }
            guard let detail = try? await api.project(n) else { report.failed.append(n); continue }
            let changes = DrawingChanges.between(entry, detail.files)
            guard changes.needsDownload else {
                cache.markUpdateAvailable(n, nil)
                continue
            }
            let newBytes = detail.files.filter { f in
                !entry.files.contains { $0.fileID == f.fileID && $0.downloaded
                    && DrawingChanges.sameVersion(bytes: $0.bytes, updatedAt: $0.updatedAt, as: f) == true }
            }.reduce(Int64(0)) { $0 + $1.bytes }
            if downloadsAllowed, hasRoom(for: newBytes) {
                if await fetch(n, jobType: entry.checklistJobType, status: status) {
                    if !changes.isEmpty { report.updated.append(n) }
                    continue
                }
                report.failed.append(n)
            } else if downloadsAllowed {
                report.noRoom.append(n)
            }
            if !changes.isEmpty {
                cache.markUpdateAvailable(n, changes)
                status(n, cache.status(n))
                report.updateAvailable.append(n)
            }
        }
        return report
    }

    private func fetch(_ n: String, jobType: JobType, status: @escaping (String, OfflineStatus) -> Void) async -> Bool {
        do {
            try await downloader.download(projectNumber: n, jobType: jobType, auto: true) { p in
                status(n, .downloading(percent: p.percent))
            }
            status(n, cache.status(n))
            return true
        } catch {
            status(n, cache.status(n))
            return false
        }
    }
}
