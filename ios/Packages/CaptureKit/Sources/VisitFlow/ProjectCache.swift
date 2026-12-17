import CaptureCore
import CaptureModels
import Foundation

// C-02 Project list + offline download. A downloaded project is a folder on the iPad:
//
//   Projects/index.json                small cache index: one entry per downloaded project
//   Projects/<project number>/project.json     project detail (scope, address, job type, file list)
//   Projects/<project number>/checklist.json   checklist response (standard + plan gen questions + Fable)
//   Projects/<project number>/files/<file>     each downloaded drawing
//
// A download goes to `<project number>.partial/` first and replaces the old folder only when it finished, so a
// failed download never breaks a project that was already ready offline.

/// One downloaded file.
public struct CachedFile: Codable, Equatable, Sendable, Identifiable {
    public var fileID: String
    public var label: String
    public var kind: String
    public var contentType: String
    /// Inside the project folder, e.g. "files/F1.pdf". nil when the download failed.
    public var relativePath: String?
    public var id: String { fileID }
    public var downloaded: Bool { relativePath != nil }
    public var isPDF: Bool { contentType == "application/pdf" || label.lowercased().hasSuffix(".pdf") }
}

/// Whether plan gen questions came with the checklist.
public enum QuestionsStatus: Codable, Equatable, Sendable {
    case none
    case loaded(count: Int)
    /// The file was there but this app can't read it (format or version). Logged; the engineer sees the message.
    case unreadable(ErrorCode)
}

public struct CachedProject: Codable, Equatable, Sendable {
    public var projectNumber: String
    public var address: String
    public var jobType: JobType?
    /// The job type the checklist was downloaded for.
    public var checklistJobType: JobType
    public var scopeSummary: String
    public var downloadedAt: String
    public var files: [CachedFile]
    public var questions: QuestionsStatus
    public var fableStatus: ChecklistFile.FableStatus
    /// Hub's project type and whether Site Capture has a checklist for it (nil in projects downloaded before this).
    public var hubProjectType: String? = nil
    public var siteCaptureSupport: String? = nil
    public var missingFiles: Int { files.filter { !$0.downloaded }.count }
}

public struct CacheIndex: Codable, Equatable, Sendable {
    public var projects: [String: CachedProject] = [:]
    /// The engineer whose downloads these are (AS-6). nil in caches written before the B6 review.
    public var engineerID: String?
    public init() {}
}

/// How a project stands on this iPad.
public enum OfflineStatus: Equatable, Sendable {
    case notDownloaded
    case downloading(percent: Int)
    case ready
    case readyMissingFiles(Int)
    case failed(String)

    public var label: String {
        switch self {
        case .notDownloaded: return "Not downloaded"
        case .downloading(let p): return "Downloading \(p)%"
        case .ready: return "Ready offline"
        case .readyMissingFiles(let n): return "Ready offline (\(n) drawing\(n == 1 ? "" : "s") missing)"
        case .failed(let m): return "Download failed: \(m)"
        }
    }

    public var isReady: Bool {
        switch self {
        case .ready, .readyMissingFiles: return true
        default: return false
        }
    }
}

/// The project cache folder. All writes are atomic (temp file, then rename).
public final class ProjectCache {
    public let root: URL
    let fm = FileManager.default

    public init(root: URL) { self.root = root }

    var indexURL: URL { root.appendingPathComponent("index.json") }
    public func folder(_ projectNumber: String) -> URL { root.appendingPathComponent(projectNumber, isDirectory: true) }
    func partialFolder(_ projectNumber: String) -> URL {
        root.appendingPathComponent(projectNumber + ".partial", isDirectory: true)
    }

    public func index() -> CacheIndex {
        guard let d = try? Data(contentsOf: indexURL), var i = try? JSONDecoder().decode(CacheIndex.self, from: d)
        else { return CacheIndex() }
        // Only real project numbers are folders (AS-5): an entry with any other key is ignored.
        i.projects = i.projects.filter { Identifiers.isProjectNumber($0.key) }
        return i
    }

    /// A project number from the server or the cache index, checked before it becomes a folder name (AS-5): a number
    /// like ".." would otherwise make `remove` or a download delete the whole app folder.
    func checked(_ projectNumber: String) throws -> String {
        guard Identifiers.isProjectNumber(projectNumber) else { throw ServerError(code: .hubProjectNotFound) }
        return projectNumber
    }

    /// Called whenever an engineer is signed in (AS-6). Downloads belong to the engineer who made them: Hub decides
    /// per engineer which projects (addresses, drawings) they may see. When someone else signs in on this device, the
    /// earlier engineer's downloads are removed. Visits are never touched here. A cache from before this rule (no
    /// owner yet) is adopted by the first engineer, so an app update in the field keeps the downloads.
    public func claim(forEngineer engineerID: String) {
        var i = index()
        if i.engineerID == engineerID { return }
        if i.engineerID != nil {
            for name in (try? fm.contentsOfDirectory(atPath: root.path)) ?? [] where name != "index.json" {
                try? fm.removeItem(at: root.appendingPathComponent(name))
            }
            i = CacheIndex()
        }
        i.engineerID = engineerID
        try? writeIndex(i)
    }

    func writeIndex(_ i: CacheIndex) throws {
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        try PackageJSON.encode(i).write(to: indexURL, options: .atomic)
    }

    public func entry(_ projectNumber: String) -> CachedProject? { index().projects[projectNumber] }

    public func status(_ projectNumber: String) -> OfflineStatus {
        guard let e = entry(projectNumber) else { return .notDownloaded }
        return e.missingFiles == 0 ? .ready : .readyMissingFiles(e.missingFiles)
    }

    public func detail(_ projectNumber: String) -> ProjectDetail? {
        guard let d = try? Data(contentsOf: folder(projectNumber).appendingPathComponent("project.json")) else { return nil }
        return try? JSONDecoder().decode(ProjectDetail.self, from: d)
    }

    public func checklist(_ projectNumber: String) -> ChecklistResponse? {
        guard let d = try? Data(contentsOf: folder(projectNumber).appendingPathComponent("checklist.json")) else {
            return nil
        }
        return try? JSONDecoder().decode(ChecklistResponse.self, from: d)
    }

    /// The plan gen questions downloaded with the checklist, read with the one reader (SiteQuestionsFormat).
    public func questions(_ projectNumber: String) -> SiteQuestionSet? {
        guard let raw = checklist(projectNumber)?.questions, !raw.isNull,
              let data = try? JSONEncoder().encode(raw) else { return nil }
        return try? SiteQuestionsFormat.readQuestions(data)
    }

    public func fileURL(_ projectNumber: String, _ file: CachedFile) -> URL? {
        guard Identifiers.isProjectNumber(projectNumber), let rel = file.relativePath,
              rel.hasPrefix("files/"), RelativePath.isValid(rel) else { return nil }
        let u = folder(projectNumber).appendingPathComponent(rel)
        return fm.fileExists(atPath: u.path) ? u : nil
    }

    /// Remove a downloaded project (its visits are not touched; they live in their own folders).
    public func remove(_ projectNumber: String) throws {
        let projectNumber = try checked(projectNumber)
        var i = index()
        i.projects[projectNumber] = nil
        try writeIndex(i)
        if fm.fileExists(atPath: folder(projectNumber).path) { try fm.removeItem(at: folder(projectNumber)) }
    }

    /// File name for a downloaded file: the ID made safe, plus an extension from the content type.
    static func fileName(_ f: ProjectFile) -> String {
        let safe = String(f.fileID.map { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" ? $0 : "_" })
        let ext: String
        switch f.contentType {
        case "application/pdf": ext = "pdf"
        case "image/jpeg": ext = "jpg"
        case "image/png": ext = "png"
        default:
            let e = ((f.label ?? "") as NSString).pathExtension.lowercased()
            ext = e.isEmpty ? "bin" : String(e.filter { $0.isLetter || $0.isNumber })
        }
        return "\(safe).\(ext)"
    }

    // MARK: writing a download (used by ProjectDownloader)

    func beginPartial(_ projectNumber: String) throws -> URL {
        let p = partialFolder(try checked(projectNumber))
        if fm.fileExists(atPath: p.path) { try fm.removeItem(at: p) }
        try fm.createDirectory(at: p.appendingPathComponent("files"), withIntermediateDirectories: true)
        return p
    }

    func discardPartial(_ projectNumber: String) {
        guard Identifiers.isProjectNumber(projectNumber) else { return }
        try? fm.removeItem(at: partialFolder(projectNumber))
    }

    /// Swap the finished partial folder in, then record it in the index (index last).
    func commitPartial(_ entry: CachedProject) throws {
        _ = try checked(entry.projectNumber)
        let final = folder(entry.projectNumber), partial = partialFolder(entry.projectNumber)
        if fm.fileExists(atPath: final.path) { try fm.removeItem(at: final) }
        try fm.moveItem(at: partial, to: final)
        var i = index()
        i.projects[entry.projectNumber] = entry
        try writeIndex(i)
    }
}

/// Fetches a downloaded file's bytes. The app uses URLSession for https URLs; `LocalFileFetcher` reads file URLs
/// (the demo server's drawings, and tests).
public protocol FileFetching: Sendable {
    func fetch(_ url: URL) async throws -> Data
}

public struct LocalFileFetcher: FileFetching {
    public init() {}
    public func fetch(_ url: URL) async throws -> Data {
        guard url.isFileURL else { throw ServerError(code: .hubFileUnavailable) }
        return try Data(contentsOf: url)
    }
}

/// Progress of one download, for the progress bar.
public struct DownloadProgress: Equatable, Sendable {
    public var done: Int
    public var total: Int
    public var percent: Int { total == 0 ? 0 : min(100, done * 100 / total) }
}

/// Downloads one project for offline use: detail, every file, and the checklist (with the plan gen questions).
public final class ProjectDownloader {
    let api: ServerAPI
    let cache: ProjectCache
    let fetcher: FileFetching
    let log: FlowLog
    let now: () -> Date

    public init(api: ServerAPI, cache: ProjectCache, fetcher: FileFetching, log: FlowLog = NoFlowLog(),
                now: @escaping () -> Date = Date.init) {
        self.api = api; self.cache = cache; self.fetcher = fetcher; self.log = log; self.now = now
    }

    /// Download `projectNumber` with the checklist for `jobType` (the engineer confirms the job type first).
    /// A file that can't be downloaded is noted and the rest goes on ("You can still start the visit").
    /// Fails only when the project detail or the checklist can't be fetched; an earlier download stays as it was.
    @discardableResult
    public func download(projectNumber: String, jobType: JobType,
                         progress: (DownloadProgress) -> Void = { _ in }) async throws -> CachedProject {
        let ctx = ["project_number": projectNumber]
        log.log(.projectDownloadStarted, ctx)
        do {
            let partial = try cache.beginPartial(projectNumber)
            let detail = try await api.project(projectNumber)
            var p = DownloadProgress(done: 1, total: detail.files.count + 2)
            progress(p)
            try PackageJSON.encode(detail).write(to: partial.appendingPathComponent("project.json"), options: .atomic)

            var files: [CachedFile] = []
            for f in detail.files {
                var cf = CachedFile(fileID: f.fileID, label: f.label ?? f.fileID, kind: f.kind,
                                    contentType: f.contentType, relativePath: nil)
                do {
                    let url = try await api.fileDownloadURL(projectNumber: projectNumber, fileID: f.fileID)
                    let data = try await fetcher.fetch(url)
                    let rel = "files/" + ProjectCache.fileName(f)
                    try data.write(to: partial.appendingPathComponent(rel), options: .atomic)
                    cf.relativePath = rel
                } catch {
                    let code = (error as? ServerError)?.code ?? .hubFileUnavailable
                    log.log(.projectDownloadFailed, ctx.merging(["code": code.rawValue, "file_id": f.fileID]) { a, _ in a })
                }
                files.append(cf)
                p.done += 1
                progress(p)
            }

            let checklist = try await api.checklist(projectNumber: projectNumber, jobType: jobType)
            try PackageJSON.encode(checklist).write(to: partial.appendingPathComponent("checklist.json"),
                                                    options: .atomic)
            let qs = questionsStatus(checklist, ctx: ctx)
            p.done += 1
            progress(p)

            let entry = CachedProject(projectNumber: projectNumber, address: detail.address, jobType: detail.jobType,
                                      checklistJobType: jobType, scopeSummary: detail.scopeSummary,
                                      downloadedAt: Timestamps.string(now()), files: files, questions: qs,
                                      fableStatus: checklist.fable.status,
                                      hubProjectType: detail.hubProjectType,
                                      siteCaptureSupport: detail.siteCaptureSupport)
            try cache.commitPartial(entry)
            log.log(.projectDownloadDone, ctx.merging(["files": "\(files.count)",
                                                       "files_missing": "\(entry.missingFiles)"]) { a, _ in a })
            return entry
        } catch {
            cache.discardPartial(projectNumber)
            let code = (error as? ServerError)?.code ?? .hubUnavailable
            log.log(.projectDownloadFailed, ctx.merging(["code": code.rawValue]) { a, _ in a })
            throw error
        }
    }

    func questionsStatus(_ c: ChecklistResponse, ctx: [String: String]) -> QuestionsStatus {
        guard let raw = c.questions, !raw.isNull else {
            log.log(.checklistQuestionsUnavailable, ctx.merging(["code": ErrorCode.checklistQuestionsUnavailable.rawValue]) { a, _ in a })
            return .none
        }
        do {
            let set = try SiteQuestionsFormat.readQuestions(try JSONEncoder().encode(raw))
            log.log(.checklistQuestionsLoaded, ctx.merging(["count": "\(set.siteVisitQuestions.count)",
                                                            "question_set_id": set.questionSetID]) { a, _ in a })
            return .loaded(count: set.siteVisitQuestions.count)
        } catch {
            log.log(.checklistQuestionsUnavailable, ctx.merging(["code": ErrorCode.checklistQuestionsFormat.rawValue]) { a, _ in a })
            return .unreadable(.checklistQuestionsFormat)
        }
    }
}

/// One row of the project list.
public struct ProjectRow: Equatable, Sendable, Identifiable {
    public var projectNumber: String
    public var address: String
    public var jobType: JobType?
    public var scopeSummary: String
    public var offline: OfflineStatus
    public var hubProjectType: String? = nil
    public var siteCaptureSupport: String? = nil
    public var id: String { projectNumber }
    /// UX-S18: the list leads with the street address.
    public var headline: String { address.isEmpty ? "Project \(projectNumber)" : address }
    /// "Remodel", or Hub's kind of project when no job type is set ("Deck/Patio/Porch"), or "Job type not set".
    public var typeLine: String { ProjectTypeAdvice.typeLine(jobType: jobType, hubProjectType: hubProjectType) }
    /// Set when Site Capture has no checklist for this kind of project yet.
    public var supportNote: String? { ProjectTypeAdvice.note(hubProjectType: hubProjectType, support: siteCaptureSupport) }

    /// Search by street, number, project number or scope (case and spaces ignored).
    public func matches(_ query: String) -> Bool {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return true }
        let hay = [address, projectNumber, scopeSummary, jobType?.label ?? ""].joined(separator: " ").lowercased()
        return words.allSatisfy { hay.contains($0) }
    }
}

/// The project list screen: from the server when online, from the cache when not.
public final class ProjectListModel {
    public private(set) var rows: [ProjectRow] = []
    /// Shown above the list (e.g. "Offline: showing projects downloaded to this iPad.").
    public private(set) var message: String?
    public private(set) var isOffline = false
    let api: ServerAPI
    let cache: ProjectCache
    let log: FlowLog

    public static let offlineMessage = "Offline: showing projects downloaded to this iPad."

    public init(api: ServerAPI, cache: ProjectCache, log: FlowLog = NoFlowLog()) {
        self.api = api; self.cache = cache; self.log = log
        rows = cachedRows()
    }

    func cachedRows() -> [ProjectRow] {
        cache.index().projects.values.sorted { $0.projectNumber < $1.projectNumber }.map {
            ProjectRow(projectNumber: $0.projectNumber, address: $0.address, jobType: $0.jobType,
                       scopeSummary: $0.scopeSummary, offline: cache.status($0.projectNumber),
                       hubProjectType: $0.hubProjectType, siteCaptureSupport: $0.siteCaptureSupport)
        }
    }

    public func refresh() async {
        do {
            let list = try await api.projects()
            var out = list.map {
                ProjectRow(projectNumber: $0.projectNumber, address: $0.address, jobType: $0.jobType,
                           scopeSummary: $0.scopeSummary, offline: cache.status($0.projectNumber),
                           hubProjectType: $0.hubProjectType, siteCaptureSupport: $0.siteCaptureSupport)
            }
            // Downloaded projects the server no longer lists stay visible (their visits may still be open).
            let listed = Set(out.map(\.projectNumber))
            out += cachedRows().filter { !listed.contains($0.projectNumber) }
            rows = out
            isOffline = false
            message = nil
        } catch let e as ServerError {
            rows = cachedRows()
            isOffline = e.code == .hubUnavailable
            message = e.code == .authSessionExpired ? "Sign in again to see new projects. Downloaded projects still work."
                : e.code.userMessage
        } catch {
            rows = cachedRows()
            isOffline = true
            message = Self.offlineMessage
        }
    }

    /// Mark a row as downloading (the screen calls this from the downloader's progress).
    public func setStatus(_ projectNumber: String, _ s: OfflineStatus) {
        if let i = rows.firstIndex(where: { $0.projectNumber == projectNumber }) { rows[i].offline = s }
    }

    /// After a download finished or failed, read the cache again.
    public func reloadStatus(_ projectNumber: String) {
        setStatus(projectNumber, cache.status(projectNumber))
    }
}

/// What the app says about Hub's kind of project. Site Capture's checklists cover work on an existing building
/// (remodel, addition, ADU, garage conversion). For other kinds (decks, retaining walls, new homes, civil work,
/// inspections) the engineer is told plainly and can still do a visit with the closest job type.
public enum ProjectTypeAdvice {
    public static func typeLine(jobType: JobType?, hubProjectType: String?) -> String {
        if let jobType { return jobType.label }
        let kind = (hubProjectType ?? "").trimmingCharacters(in: .whitespaces)
        return kind.isEmpty ? "Job type not set" : kind
    }

    /// nil when there is a checklist for this kind of project, or the kind isn't known.
    public static func note(hubProjectType: String?, support: String?) -> String? {
        guard support == "not_set_up" else { return nil }
        let kind = (hubProjectType ?? "").trimmingCharacters(in: .whitespaces)
        let what = kind.isEmpty ? "this kind of project" : "\"\(kind)\" projects"
        return "Site Capture isn't set up for \(what) yet. You can still do the visit: pick the closest job type "
            + "below. The checklist won't cover everything, so add photos and voice notes for what it misses."
    }
}
