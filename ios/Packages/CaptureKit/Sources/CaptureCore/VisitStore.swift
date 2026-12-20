import CaptureModels
import Foundation

// Crash-safe visit storage (docs/OFFLINE_AND_UPLOAD.md §1). One folder per visit, `<root>/<visit id>/`:
//
//   base.json        the draft as created (never rewritten; the fallback if snapshot.json is unreadable)
//   snapshot.json    {"seq": n, "draft": {...}}: the full draft after journal line n, rewritten every 50 lines
//                    (temp file, fsync, rename)
//   journal.jsonl    append-only: one line per change: `{"change":{...},"seq":n}<TAB><sha256 hex of the JSON>\n`,
//                    fsynced before `apply` returns
//   summary.json     small summary for the visit list (kept even after local files are freed)
//   files/           photos/, notes/, scans/, floorplan_<floor>.usdz ... at their package-relative paths;
//                    written to files/.tmp/ first, fsynced, then renamed into place
//   recovered/       torn journal tails kept for inspection (never deleted silently)
//   upload/          the upload queue (UploadQueue)
//   package/<visit id>/  the assembled package (PackageAssembler)

public enum StoreError: Error, Equatable, Sendable {
    case invalidVisitID(String)
    case visitExists(String)
    case visitNotFound(String)
    case invalidPath(String)
    /// The disk write failed; the change was NOT saved. `diskFull` when the iPad has no space left.
    case writeFailed(diskFull: Bool)
    case unreadable(String)
    case fileMissing(String)
    /// A journal line with a valid checksum that this app version can't read (written by a newer app). The visit is
    /// left untouched; the engineer must update the app.
    case newerAppVersion(String)

    public var code: ErrorCode {
        switch self {
        case .writeFailed: return .storeWriteFailed
        case .newerAppVersion: return .visitNewerApp
        case .visitNotFound: return .visitNotFound
        default: return .badRequest
        }
    }
}

/// One row of the visit list.
public struct VisitSummary: Codable, Equatable, Sendable {
    public var visitID: String
    public var projectNumber: String?
    /// Street address (shown on screen only; never logged).
    public var address: String
    public var jobType: JobType
    public var state: VisitState
    public var startedAt: String
    public var replaces: String?
    /// True once the engineer freed the local files after upload.
    public var localFilesDeleted: Bool
    public var uploadPhase: UploadPhase

    enum CodingKeys: String, CodingKey {
        case visitID = "visit_id", projectNumber = "project_number", address, jobType = "job_type", state
        case startedAt = "started_at", replaces, localFilesDeleted = "local_files_deleted"
        case uploadPhase = "upload_phase"
    }
}

/// What crash recovery found and repaired when a visit was opened.
public struct RecoveryReport: Equatable, Sendable {
    /// Journal lines replayed after the snapshot.
    public var replayedLines: Int = 0
    /// Bytes cut from the end of the journal (a torn last write). 0 = journal was intact.
    public var truncatedBytes: Int = 0
    /// Where the cut bytes were kept, relative to the visit folder.
    public var tornTailSavedAt: String?
    /// Half-written files deleted from files/.tmp/.
    public var tempFilesDeleted: Int = 0
    /// Files in files/ that no change names (package-relative paths). Kept; the engineer attaches or discards them.
    public var orphanFiles: [String] = []
    /// Orphans not reported at an earlier launch (only these count as a new recovery; A7 review).
    public var newOrphanFiles: [String] = []
    /// snapshot.json could not be read; the draft was rebuilt from base.json and the whole journal.
    public var snapshotUnreadable: Bool = false

    public var repairedAnything: Bool {
        truncatedBytes > 0 || tempFilesDeleted > 0 || !newOrphanFiles.isEmpty || snapshotUnreadable
    }
}

public final class VisitStore {
    public let root: URL
    let fs: FileSystem
    let log: AppLog?
    /// Lines between snapshots.
    public var snapshotInterval = 50
    private let lock = NSLock()
    private var openSessions: [String: WeakSession] = [:]
    private struct WeakSession { weak var session: VisitSession? }

    /// `root` is the Visits folder (`<app container>/Visits`); each visit is a sub-folder named by its ID.
    public init(root: URL, fileSystem: FileSystem = RealFileSystem(), log: AppLog? = nil) {
        self.root = root; self.fs = fileSystem; self.log = log
    }

    /// The engineer who recorded a visit (from base.json, which never changes after the visit starts), or nil.
    public func engineerID(of visitID: String) -> String? {
        guard Identifiers.isVisitID(visitID),
              let d = try? fs.read(visitFolder(visitID).appendingPathComponent(VisitFiles.base)),
              let draft = try? JSONDecoder().decode(VisitDraft.self, from: d) else { return nil }
        return draft.engineer.engineerID
    }

    public func visitFolder(_ visitID: String) -> URL { root.appendingPathComponent(visitID, isDirectory: true) }

    /// Start a new visit from a draft (usually fresh; a correction arrives already filled).
    public func create(_ draft: VisitDraft) throws -> VisitSession {
        try create(draft, importing: [])
    }

    /// Create a visit whose files already exist elsewhere (a correction): the files are copied in first (each
    /// atomically), then the visit that names them is written.
    func create(_ draft: VisitDraft, importing: [(from: URL, to: String)]) throws -> VisitSession {
        guard Identifiers.isVisitID(draft.visitID) else { throw StoreError.invalidVisitID(draft.visitID) }
        lock.lock(); defer { lock.unlock() }
        let folder = visitFolder(draft.visitID)
        if fs.fileExists(folder.appendingPathComponent(VisitFiles.base)) { throw StoreError.visitExists(draft.visitID) }
        for (_, rel) in importing { try RelativePath.validate(rel) }
        do {
            try fs.createDirectory(folder.appendingPathComponent(VisitFiles.files))
            let tmp = folder.appendingPathComponent(VisitFiles.tmp)
            let filesTmp = folder.appendingPathComponent(VisitFiles.files).appendingPathComponent(VisitFiles.tmp)
            for (src, rel) in importing {
                let dest = folder.appendingPathComponent(VisitFiles.files).appendingPathComponent(rel)
                let part = filesTmp.appendingPathComponent("\(UUID().uuidString).part")
                try fs.createDirectory(filesTmp)
                try fs.createDirectory(dest.deletingLastPathComponent())
                try fs.copyAndSync(from: src, to: part)
                try fs.rename(part, to: dest)
            }
            try fs.writeAtomically(try VisitFiles.encoder.encode(draft), to: folder.appendingPathComponent(VisitFiles.base),
                                   tempDirectory: tmp)
            try fs.writeAtomically(try VisitFiles.encoder.encode(Snapshot(seq: 0, draft: draft)),
                                   to: folder.appendingPathComponent(VisitFiles.snapshot), tempDirectory: tmp)
            if !fs.fileExists(folder.appendingPathComponent(VisitFiles.journal)) {
                try fs.writeAndSync(Data(), to: folder.appendingPathComponent(VisitFiles.journal))
            }
            try writeSummary(for: draft, localFilesDeleted: false)
        } catch {
            // Start failed (usually a full disk): leave nothing behind, so the list never shows a visit the engineer
            // never saw start, and Start can be tried again. There was no visit here before (base.json was absent).
            try? fs.remove(folder)
            throw logWriteFailure(error, visitID: draft.visitID, projectNumber: draft.project.projectNumber)
        }
        let s = VisitSession(store: self, folder: folder, draft: draft, lastSeq: 0, snapshotSeq: 0,
                             journalLength: 0, recovery: RecoveryReport())
        openSessions[draft.visitID] = WeakSession(session: s)
        return s
    }

    /// Open a saved visit. Runs crash recovery (replay, torn-tail cut, temp clean-up, orphan list) every time it is
    /// loaded from disk. Returns the already-open session if there is one, so two writers never share a journal.
    public func open(visitID: String) throws -> VisitSession {
        lock.lock(); defer { lock.unlock() }
        if let s = openSessions[visitID]?.session { return s }
        let s = try recover(visitID: visitID)
        openSessions[visitID] = WeakSession(session: s)
        return s
    }

    /// Every visit on this iPad, newest first.
    public func listVisits() throws -> [VisitSummary] {
        guard fs.isDirectory(root) else { return [] }
        var out: [VisitSummary] = []
        for name in try fs.contentsOfDirectory(root) where Identifiers.isVisitID(name) {
            let folder = visitFolder(name)
            var summary: VisitSummary
            if let d = try? fs.read(folder.appendingPathComponent(VisitFiles.summary)),
               let s = try? JSONDecoder().decode(StoredSummary.self, from: d) {
                summary = s.summary(phase: .savedOnDevice)
            } else if let d = try? fs.read(folder.appendingPathComponent(VisitFiles.base)),
                      let draft = try? JSONDecoder().decode(VisitDraft.self, from: d) {
                summary = StoredSummary(draft, localFilesDeleted: false).summary(phase: .savedOnDevice)
            } else {
                continue  // a folder from a create that crashed before writing anything
            }
            summary.uploadPhase = (try? UploadQueueFile.load(visitFolder: folder, fileSystem: fs))?.phase ?? .savedOnDevice
            out.append(summary)
        }
        return out.sorted { $0.startedAt > $1.startedAt }
    }

    /// Visits still being captured that correct `visitID` (they need its local files).
    public func inProgressCorrections(of visitID: String) throws -> [String] {
        try listVisits().filter { $0.replaces == visitID && $0.state == .inProgress }.map(\.visitID)
    }

    /// Free the iPad's copy of an uploaded visit. Refused unless `DeletionPolicy` allows it. Keeps the journal,
    /// snapshots and summary so the visit stays in the history list.
    public func freeLocalFiles(visitID: String, decision: DeletionDecision) throws {
        guard decision.allowed else { return }
        let folder = visitFolder(visitID)
        try fs.remove(folder.appendingPathComponent(VisitFiles.files))
        try fs.remove(folder.appendingPathComponent(VisitFiles.package))
        let draft = try JSONDecoder().decode(VisitDraft.self, from: fs.read(folder.appendingPathComponent(VisitFiles.base)))
        var s = StoredSummary(draft, localFilesDeleted: true)
        if let d = try? fs.read(folder.appendingPathComponent(VisitFiles.summary)),
           let old = try? JSONDecoder().decode(StoredSummary.self, from: d) {
            s = old; s.localFilesDeleted = true
        }
        try fs.writeAtomically(try VisitFiles.encoder.encode(s), to: folder.appendingPathComponent(VisitFiles.summary),
                               tempDirectory: folder.appendingPathComponent(VisitFiles.tmp))
        log?.log(.storeLocalDeleted, visitID: visitID, projectNumber: s.projectNumber)
    }

    // MARK: internals

    func writeSummary(for draft: VisitDraft, localFilesDeleted: Bool) throws {
        let folder = visitFolder(draft.visitID)
        try fs.writeAtomically(try VisitFiles.encoder.encode(StoredSummary(draft, localFilesDeleted: localFilesDeleted)),
                               to: folder.appendingPathComponent(VisitFiles.summary),
                               tempDirectory: folder.appendingPathComponent(VisitFiles.tmp))
    }

    func logWriteFailure(_ error: Error, visitID: String, projectNumber: String?) -> Error {
        let full = (error as? FileSystemError)?.isDiskFull ?? false
        log?.log(.storeWriteFailed, level: .error, visitID: visitID, projectNumber: projectNumber,
                 code: .storeWriteFailed, fields: ["disk_full": .bool(full)])
        return StoreError.writeFailed(diskFull: full)
    }

    private func recover(visitID: String) throws -> VisitSession {
        let folder = visitFolder(visitID)
        guard let baseData = try? fs.read(folder.appendingPathComponent(VisitFiles.base)) else {
            throw StoreError.visitNotFound(visitID)
        }
        let base: VisitDraft
        do { base = try JSONDecoder().decode(VisitDraft.self, from: baseData) } catch {
            throw StoreError.unreadable("base.json")
        }
        var report = RecoveryReport()
        var snapshot = Snapshot(seq: 0, draft: base)
        if let d = try? fs.read(folder.appendingPathComponent(VisitFiles.snapshot)) {
            if let s = try? JSONDecoder().decode(Snapshot.self, from: d) { snapshot = s } else { report.snapshotUnreadable = true }
        } else {
            report.snapshotUnreadable = true
        }

        // Read the journal; stop at the first line that is torn or fails its checksum.
        let journalURL = folder.appendingPathComponent(VisitFiles.journal)
        let bytes = (try? fs.read(journalURL)) ?? Data()
        let parsed = Journal.parse(bytes)
        let pn = snapshot.draft.project.projectNumber
        if parsed.undecodable {
            log?.log(.storeJournalTruncated, level: .error, visitID: visitID, projectNumber: pn, code: .visitNewerApp,
                     fields: ["last_good_seq": .number(Double(parsed.lines.last?.seq ?? 0)), "action": .string("refused_open")])
            throw StoreError.newerAppVersion(visitID)
        }
        if parsed.goodLength < bytes.count {
            let tail = bytes.subdata(in: parsed.goodLength..<bytes.count)
            let rel = "\(VisitFiles.recovered)/journal-tail-after-\(parsed.lines.last?.seq ?? 0)-\(UUID().uuidString.prefix(8)).bin"
            do {
                try fs.createDirectory(folder.appendingPathComponent(VisitFiles.recovered))
                try fs.writeAndSync(tail, to: folder.appendingPathComponent(rel))
                try fs.truncate(journalURL, to: Int64(parsed.goodLength))
            } catch {
                throw logWriteFailure(error, visitID: visitID, projectNumber: pn)
            }
            report.truncatedBytes = tail.count
            report.tornTailSavedAt = rel
            log?.log(.storeJournalTruncated, level: .warn, visitID: visitID, projectNumber: pn,
                     code: .storeJournalTruncated,
                     fields: ["dropped_bytes": .number(Double(tail.count)),
                              "last_good_seq": .number(Double(parsed.lines.last?.seq ?? 0))])
        }

        // Replay lines after the snapshot.
        var draft = snapshot.draft
        var lastSeq = snapshot.seq
        for line in parsed.lines where line.seq > snapshot.seq {
            do { try line.change.apply(to: &draft) } catch {
                // Cannot happen for a change that was checked before it was journaled; keep going without it.
                continue
            }
            lastSeq = line.seq
            report.replayedLines += 1
        }
        lastSeq = max(lastSeq, parsed.lines.last?.seq ?? 0)

        // Half-written files (never named by the journal) are deleted.
        for tmpDir in [folder.appendingPathComponent(VisitFiles.files).appendingPathComponent(VisitFiles.tmp),
                       folder.appendingPathComponent(VisitFiles.tmp)] where fs.isDirectory(tmpDir) {
            let names = (try? fs.contentsOfDirectory(tmpDir)) ?? []
            report.tempFilesDeleted += names.count
            for n in names { try? fs.remove(tmpDir.appendingPathComponent(n)) }
        }

        // Files that no change names are kept and listed.
        let referenced = VisitFiles.referencedFiles(draft)
        let onDisk = (try? fs.allFiles(under: folder.appendingPathComponent(VisitFiles.files))) ?? []
        // v2: ARKit world maps (files/worldmaps/) are local working data, never package files: not orphans.
        report.orphanFiles = onDisk.filter {
            !$0.hasPrefix(VisitFiles.tmp + "/") && !$0.hasPrefix(VisitFiles.worldMaps + "/") && !referenced.contains($0)
        }
        // An orphan already reported at an earlier launch is not a new recovery (nothing new happened).
        let reportedURL = folder.appendingPathComponent(VisitFiles.orphansReported)
        let reported = (try? fs.read(reportedURL)).flatMap { try? JSONDecoder().decode([String].self, from: $0) } ?? []
        report.newOrphanFiles = report.orphanFiles.filter { !reported.contains($0) }
        if Set(reported) != Set(report.orphanFiles), let data = try? JSONEncoder().encode(report.orphanFiles.sorted()) {
            try? fs.writeAtomically(data, to: reportedURL, tempDirectory: folder.appendingPathComponent(VisitFiles.tmp))
        }
        for path in report.newOrphanFiles {
            log?.log(.storeOrphanFile, level: .warn, visitID: visitID, projectNumber: pn,
                     fields: ["path": .string(path)])
        }
        if report.repairedAnything {
            log?.log(.storeRecoveredAfterCrash, level: .warn, visitID: visitID, projectNumber: pn,
                     fields: ["replayed_lines": .number(Double(report.replayedLines)),
                              "truncated_bytes": .number(Double(report.truncatedBytes)),
                              "temp_files_deleted": .number(Double(report.tempFilesDeleted)),
                              "orphan_files": .number(Double(report.orphanFiles.count)),
                              "snapshot_unreadable": .bool(report.snapshotUnreadable)])
        }
        let session = VisitSession(store: self, folder: folder, draft: draft, lastSeq: lastSeq,
                                   snapshotSeq: report.snapshotUnreadable ? 0 : snapshot.seq,
                                   journalLength: parsed.goodLength, recovery: report)
        if report.snapshotUnreadable { try? session.writeSnapshot() }
        return session
    }
}

/// An open visit. Screens and capture code change it only through `apply`, `saveFile` and `importFile`.
public final class VisitSession: VisitWriter {
    public let visitFolder: URL
    public var visitID: String { draft.visitID }
    public private(set) var draft: VisitDraft
    /// What crash recovery found when this visit was opened.
    public private(set) var recovery: RecoveryReport
    /// Files kept by recovery that no change names (package-relative paths).
    public var orphanFiles: [String] { recovery.orphanFiles }
    public private(set) var lastSeq: Int
    let store: VisitStore
    private var snapshotSeq: Int
    private var journalLength: Int
    private var journalNeedsRepair = false
    private let lock = NSLock()
    private var fs: FileSystem { store.fs }

    init(store: VisitStore, folder: URL, draft: VisitDraft, lastSeq: Int, snapshotSeq: Int, journalLength: Int,
         recovery: RecoveryReport) {
        self.store = store; self.visitFolder = folder; self.draft = draft; self.lastSeq = lastSeq
        self.snapshotSeq = snapshotSeq; self.journalLength = journalLength; self.recovery = recovery
    }

    private var filesRoot: URL { visitFolder.appendingPathComponent(VisitFiles.files, isDirectory: true) }
    private var journalURL: URL { visitFolder.appendingPathComponent(VisitFiles.journal) }

    public func fileURL(_ relativePath: String) -> URL { filesRoot.appendingPathComponent(relativePath) }

    public func hasFile(_ relativePath: String) -> Bool { fs.fileExists(fileURL(relativePath)) }

    /// Journal the change (fsync), then apply it. The change is checked against a copy of the draft first, so an
    /// invalid change is never journaled. `.seal` is refused while `PackageChecker` finds problems.
    public func apply(_ change: VisitChange) throws {
        lock.lock(); defer { lock.unlock() }
        var next = draft
        try change.apply(to: &next)
        if case .seal = change {
            let problems = PackageChecker.check(draft: next, fileExists: { [fs, filesRoot] in
                fs.fileExists(filesRoot.appendingPathComponent($0))
            })
            if !problems.isEmpty {
                store.log?.log(.packageInvalid, level: .warn, visitID: draft.visitID,
                               projectNumber: draft.project.projectNumber, code: .packageInvalid,
                               fields: ["problems": .number(Double(problems.count))])
                throw SealRefused(problems: problems)
            }
        }
        let seq = lastSeq + 1
        let line: Data
        do { line = try Journal.encodeLine(seq: seq, change: change) } catch {
            throw StoreError.unreadable("change could not be encoded")
        }
        do {
            if journalNeedsRepair {
                try fs.truncate(journalURL, to: Int64(journalLength))
                journalNeedsRepair = false
            }
            try fs.appendAndSync(line, to: journalURL)
        } catch {
            // Part of the line may be on disk: cut it off now (or before the next write) so the journal stays clean.
            do { try fs.truncate(journalURL, to: Int64(journalLength)) } catch { journalNeedsRepair = true }
            throw store.logWriteFailure(error, visitID: draft.visitID, projectNumber: draft.project.projectNumber)
        }
        journalLength += line.count
        lastSeq = seq
        let summaryChanged = next.state != draft.state || next.project != draft.project
        draft = next
        if summaryChanged { try? store.writeSummary(for: draft, localFilesDeleted: false) }
        if lastSeq - snapshotSeq >= store.snapshotInterval {
            // The journal already holds the change; a failed snapshot only means a longer replay next time.
            do { try writeSnapshot() } catch {
                _ = store.logWriteFailure(error, visitID: draft.visitID, projectNumber: draft.project.projectNumber)
            }
        }
    }

    func writeSnapshot() throws {
        let data = try VisitFiles.encoder.encode(Snapshot(seq: lastSeq, draft: draft))
        try fs.writeAtomically(data, to: visitFolder.appendingPathComponent(VisitFiles.snapshot),
                               tempDirectory: visitFolder.appendingPathComponent(VisitFiles.tmp))
        snapshotSeq = lastSeq
    }

    /// Write bytes to a package-relative path ("photos/IMG_001.jpg"): files/.tmp/, fsync, rename.
    public func saveFile(_ data: Data, at relativePath: String) throws {
        try RelativePath.validate(relativePath)
        lock.lock(); defer { lock.unlock() }
        try refuseOverwritingOrphan(relativePath)
        let dest = fileURL(relativePath)
        do {
            try fs.createDirectory(dest.deletingLastPathComponent())
            try fs.writeAtomically(data, to: dest, tempDirectory: filesRoot.appendingPathComponent(VisitFiles.tmp))
        } catch {
            throw store.logWriteFailure(error, visitID: draft.visitID, projectNumber: draft.project.projectNumber)
        }
    }

    /// Copy a finished file (recorded audio, exported scan) into the visit: files/.tmp/, fsync, rename. The caller
    /// may delete its own copy afterwards.
    public func importFile(from url: URL, to relativePath: String) throws {
        try RelativePath.validate(relativePath)
        lock.lock(); defer { lock.unlock() }
        try refuseOverwritingOrphan(relativePath)
        let dest = fileURL(relativePath)
        let tmpDir = filesRoot.appendingPathComponent(VisitFiles.tmp)
        let tmp = tmpDir.appendingPathComponent("\(UUID().uuidString).part")
        do {
            try fs.createDirectory(tmpDir)
            try fs.createDirectory(dest.deletingLastPathComponent())
            try fs.copyAndSync(from: url, to: tmp)
            try fs.rename(tmp, to: dest)
        } catch {
            try? fs.remove(tmp)
            throw store.logWriteFailure(error, visitID: draft.visitID, projectNumber: draft.project.projectNumber)
        }
    }

    /// A photo, voice note, mesh or video file kept after a crash (an orphan) is never overwritten: the next one must
    /// take a new ID (`CaptureMeta.nextPhotoID(in:fileExists:)`, `V2Records.nextMeshID/nextVideoID`). Room scans and floor models are not protected: a redo of a room
    /// replaces its scan at the same path, which is the engineer's intent. Call with the lock held.
    private func refuseOverwritingOrphan(_ relativePath: String) throws {
        let protected = ["photos/", "notes/", "meshes/", "video/"]
        guard recovery.orphanFiles.contains(relativePath),
              protected.contains(where: { relativePath.hasPrefix($0) }) else { return }
        throw OrphanFileProtected(path: relativePath)
    }

    /// The engineer chose to discard a recovered file. The only way an orphan is deleted.
    public func discardOrphan(_ relativePath: String) throws {
        try RelativePath.validate(relativePath)
        lock.lock(); defer { lock.unlock() }
        guard recovery.orphanFiles.contains(relativePath) else { return }
        try fs.remove(fileURL(relativePath))
        recovery.orphanFiles.removeAll { $0 == relativePath }
    }

    /// The engineer attached a recovered file (after applying the change that names it).
    public func markOrphanAttached(_ relativePath: String) {
        lock.lock(); defer { lock.unlock() }
        recovery.orphanFiles.removeAll { $0 == relativePath }
    }
}

/// A save would have overwritten a file recovered after a crash. Pick a new file name (ID) instead.
public struct OrphanFileProtected: Error, Equatable, Sendable {
    public var path: String
}

/// `.seal` was refused: the package checks found problems (shown to the engineer).
public struct SealRefused: Error, Equatable, Sendable {
    public var problems: [String]
    public var code: ErrorCode { .packageInvalid }
}

// MARK: on-disk formats

struct Snapshot: Codable {
    var seq: Int
    var draft: VisitDraft
}

struct StoredSummary: Codable {
    var visitID: String
    var projectNumber: String?
    var address: String
    var jobType: JobType
    var state: VisitState
    var startedAt: String
    var replaces: String?
    var localFilesDeleted: Bool

    init(_ d: VisitDraft, localFilesDeleted: Bool) {
        visitID = d.visitID; projectNumber = d.project.projectNumber; address = d.project.address
        jobType = d.project.jobType; state = d.state; startedAt = d.startedAt; replaces = d.replaces
        self.localFilesDeleted = localFilesDeleted
    }

    func summary(phase: UploadPhase) -> VisitSummary {
        VisitSummary(visitID: visitID, projectNumber: projectNumber, address: address, jobType: jobType, state: state,
                     startedAt: startedAt, replaces: replaces, localFilesDeleted: localFilesDeleted, uploadPhase: phase)
    }
}

enum VisitFiles {
    static let base = "base.json"
    static let snapshot = "snapshot.json"
    static let journal = "journal.jsonl"
    static let summary = "summary.json"
    static let files = "files"
    static let tmp = ".tmp"
    /// Orphan files already reported at an earlier launch (visit folder, not package data).
    static let orphansReported = "orphans_reported.json"
    static let recovered = "recovered"
    static let package = "package"
    static let upload = "upload"
    /// v2: saved ARKit world maps, `files/worldmaps/SF-n.arworldmap` (local only, never uploaded).
    static let worldMaps = "worldmaps"

    static var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return e
    }

    /// Package-relative paths of files the draft names (so the rest are orphans).
    static func referencedFiles(_ d: VisitDraft) -> Set<String> {
        var s = Set<String>()
        for p in d.photos { s.insert(p.file) }
        for n in d.notes { s.insert(n.audioFile) }
        for r in d.scannedRooms { s.insert(PackageFormat.roomScan(r)); s.insert(PackageFormat.roomScanData(r)) }
        for r in d.floorplan.rooms { if let f = r.values.scanFile { s.insert(f) } }
        for f in d.floorplan.floors {
            if let id = FloorID(rawValue: f.id) { s.insert(PackageFormat.floorPlanModel(id)) }
        }
        // A7: the merged floor model is saved as soon as a room is scanned, before the floor record exists, and also
        // for a room still waiting for alignment (no room record yet). It is evidence the app rewrites after each
        // scan, so once any room is scanned every floor model is a known file (PackageAssembler includes it too).
        if !d.scannedRooms.isEmpty {
            for f in FloorID.allCases { s.insert(PackageFormat.floorPlanModel(f)) }
        }
        // v2 captures.
        for m in d.meshes { s.insert(m.usdzFile); s.insert(m.plyFile) }
        for v in d.videos { s.insert(v.file); s.insert(v.poseLog) }
        return s
    }
}

enum Journal {
    struct Line: Codable { var seq: Int; var change: VisitChange }

    static func encodeLine(seq: Int, change: VisitChange) throws -> Data {
        let json = try VisitFiles.encoder.encode(Line(seq: seq, change: change))
        var out = json
        out.append(0x09)
        out.append(contentsOf: Array(Digest.hex(SHA256Hasher.hash(json)).utf8))
        out.append(0x0A)
        return out
    }

    /// Lines up to the first bad one (torn, wrong checksum, or a sequence number that does not increase), and the
    /// byte length of that good prefix. Gaps are allowed: after a snapshot that is ahead of a damaged journal, new
    /// lines continue from the snapshot's number.
    static func parse(_ bytes: Data) -> (lines: [Line], goodLength: Int, undecodable: Bool) {
        var undecodable = false
        var lines: [Line] = []
        var good = 0
        var start = bytes.startIndex
        var previous = 0
        while start < bytes.endIndex {
            guard let nl = bytes[start...].firstIndex(of: 0x0A) else { break }  // last line has no newline: torn
            let raw = bytes[start..<nl]
            guard let tab = raw.lastIndex(of: 0x09) else { break }
            let json = Data(raw[raw.startIndex..<tab])
            let sum = String(decoding: raw[(tab + 1)...], as: UTF8.self)
            guard sum == Digest.hex(SHA256Hasher.hash(json)) else { break }
            // Checksum good but not decodable: written by a newer app, not torn. Never truncate that.
            guard let line = try? JSONDecoder().decode(Line.self, from: json) else { undecodable = true; break }
            guard line.seq > previous else { break }
            lines.append(line)
            previous = line.seq
            start = nl + 1
            good = start - bytes.startIndex
        }
        return (lines, good, undecodable)
    }
}
