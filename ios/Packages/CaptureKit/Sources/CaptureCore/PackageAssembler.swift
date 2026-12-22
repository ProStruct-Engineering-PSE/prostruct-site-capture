import CaptureModels
import Foundation

/// A package ready to upload: the folder `Visits/<id>/package/<visit id>/` (named by visit ID so the folder is a
/// valid package as it stands; the Python validator checks the folder name) and what the upload queue needs.
public struct AssembledPackage: Codable, Equatable, Sendable {
    public var visitID: String
    public var projectNumber: String
    public var replaces: String?
    /// The package folder.
    public var directory: URL
    public var manifest: Manifest
    /// Every file except manifest.json, with SHA-256 and MD5 (the manifest is sent with finalize, never uploaded).
    public var files: [FileToUpload]
    public var totalBytes: Int64 { files.reduce(0) { $0 + $1.bytes } }
    public var manifestURL: URL { directory.appendingPathComponent(PackageFormat.manifest) }
    public func fileURL(_ path: String) -> URL { directory.appendingPathComponent(path) }
}

public enum AssembleError: Error, Equatable, Sendable {
    /// Assemble only sealed visits (nothing may change afterwards).
    case notSealed
    case notLinked
    /// The package checks failed; the visit is not queued and the engineer sees why.
    case checkFailed([String])
    case fileMissing(String)
    /// The assembled package (or its queue) exists but no longer matches what is on disk. Never rebuilt silently:
    /// the visit stops with PACKAGE_INVALID and Talha is alerted.
    case packageChanged(String)

    public var code: ErrorCode {
        switch self {
        case .notLinked: return .visitNotLinked
        case .notSealed, .checkFailed, .fileMissing, .packageChanged: return .packageInvalid
        }
    }
}

public enum PackageAssembler {
    /// Seal (runs the checks; refuses if they fail) and assemble in one step.
    public static func sealAndAssemble(session: VisitSession, endedAt: String,
                                       timeZone: TimeZone = .current) throws -> AssembledPackage {
        if session.draft.state != .sealed { try session.apply(.seal(endedAt: endedAt)) }
        return try assemble(session: session, timeZone: timeZone)
    }

    /// Write the package for a sealed visit. Idempotent: if the package was already assembled it is returned as it
    /// is (it may already be partly uploaded, so it is never rebuilt).
    public static func assemble(session: VisitSession, timeZone: TimeZone = .current) throws -> AssembledPackage {
        let d = session.draft
        let fs = session.store.fs
        let log = session.store.log
        guard d.state == .sealed, let endedAt = d.endedAt else { throw AssembleError.notSealed }
        guard let pn = d.project.projectNumber else { throw AssembleError.notLinked }

        let packageRoot = session.visitFolder.appendingPathComponent(VisitFiles.package)
        let finalDir = packageRoot.appendingPathComponent(d.visitID)
        // Once a package has a manifest, or its upload is queued, it is never rebuilt: it may be partly uploaded,
        // and a rebuild could quietly produce different bytes (or a different date in another time zone).
        let hasManifest = fs.fileExists(finalDir.appendingPathComponent(PackageFormat.manifest))
        let queued = ((try? UploadQueueFile.load(visitFolder: session.visitFolder, fileSystem: fs)) ?? nil) != nil
        if hasManifest || queued {
            do {
                return try loadExisting(finalDir, visitID: d.visitID, projectNumber: pn, replaces: d.replaces, fs: fs)
            } catch {
                log?.log(.packageInvalid, level: .error, visitID: d.visitID, projectNumber: pn, code: .packageInvalid,
                         fields: ["reason": .string("package_changed_after_assembly")])
                throw AssembleError.packageChanged(d.visitID)
            }
        }

        let problems = PackageChecker.check(draft: d, fileExists: { session.hasFile($0) })
        guard problems.isEmpty else {
            log?.log(.packageInvalid, level: .error, visitID: d.visitID, projectNumber: pn, code: .packageInvalid,
                     fields: ["problems": .number(Double(problems.count))])
            throw AssembleError.checkFailed(problems)
        }

        // Staging folders left by an assembly that crashed: each is a full copy of the visit, so clear them.
        for name in (try? fs.contentsOfDirectory(packageRoot)) ?? [] where name.hasPrefix(".staging-") {
            try? fs.remove(packageRoot.appendingPathComponent(name))
        }
        let staging = packageRoot.appendingPathComponent(".staging-\(UUID().uuidString)")
        do {
            try fs.remove(finalDir)  // an incomplete earlier attempt without manifest.json
            try fs.createDirectory(staging)
            var written: [String] = []
            func put(_ data: Data, _ path: String) throws {
                try RelativePath.validate(path)
                let url = staging.appendingPathComponent(path)
                try fs.createDirectory(url.deletingLastPathComponent())
                try fs.writeAndSync(data, to: url)
                written.append(path)
            }
            func copy(_ path: String) throws {
                try RelativePath.validate(path)
                guard session.hasFile(path) else { throw AssembleError.fileMissing(path) }
                let url = staging.appendingPathComponent(path)
                try fs.createDirectory(url.deletingLastPathComponent())
                try fs.copyAndSync(from: session.fileURL(path), to: url)
                written.append(path)
            }
            try put(PackageJSON.encode(d.floorplan), PackageFormat.floorplan)
            try put(PackageJSON.encode(d.structure), PackageFormat.structure)
            try put(PackageJSON.encode(d.site), PackageFormat.site)
            try put(PackageJSON.encode(d.measurements), PackageFormat.measurements)
            // Optional file: only when framing was placed on the plan.
            if let framing = d.framingPlanFile { try put(PackageJSON.encode(framing), PackageFormat.framingPlan) }
            let checklist = checklistFile(d)
            try put(PackageJSON.encode(checklist), PackageFormat.checklist)
            try put(SiteQuestionsFormat.writeAnswers(siteAnswersFile(d)), PackageFormat.siteAnswers)
            // Optional file: only a visit with drawing pins has it.
            if let pins = d.drawingPinsFile { try put(PackageJSON.encode(pins), PackageFormat.drawingPins) }
            // Optional file (D-PG-9): the plan generator facts the v0.1 records have no field for.
            if let pg = d.plangenFieldsFile { try put(PackageJSON.encode(pg), PackageFormat.plangenFields) }
            // Photos and notes exactly as v0.1 (D-30: their v2 fields go into capture_v2.json).
            for p in d.photos {
                try put(PackageJSON.encode(p), PackageFormat.photoMeta(p.id))
                try copy(p.file)
            }
            for n in d.notes {
                try put(PackageJSON.encode(n), PackageFormat.noteMeta(n.id))
                try copy(n.audioFile)
            }
            // v2 additions, only when present and only in new files (a visit without them assembles byte-for-byte
            // as in v1; with them, every v0.1 file is still exactly v0.1).
            let v2 = V2Package(d, projectNumber: pn)
            if let extra = v2.captureV2 { try put(PackageJSON.encode(extra), PackageFormat.captureV2) }
            if let frames = v2.scanFrames { try put(PackageJSON.encode(frames), PackageFormat.scanFrames) }
            for m in d.meshes {
                try put(PackageJSON.encode(m), PackageFormat.meshMeta(m.id))
                try copy(m.usdzFile)
                try copy(m.plyFile)
            }
            for v in d.videos {
                try put(PackageJSON.encode(v), PackageFormat.videoMeta(v.id))
                try copy(v.file)
                try copy(v.poseLog)
            }
            var scans = Set<String>()
            for r in d.scannedRooms { scans.insert(PackageFormat.roomScan(r)); scans.insert(PackageFormat.roomScanData(r)) }
            for r in d.floorplan.rooms { if let f = r.values.scanFile { scans.insert(f) } }
            for path in scans.sorted() where session.hasFile(path) { try copy(path) }
            for floor in FloorID.allCases where session.hasFile(PackageFormat.floorPlanModel(floor)) {
                try copy(PackageFormat.floorPlanModel(floor))
            }

            var entries: [Manifest.FileEntry] = []
            var uploads: [FileToUpload] = []
            for path in written.sorted() {
                let dg = try FileDigests.of(file: staging.appendingPathComponent(path), fileSystem: fs)
                let type = PackageFormat.contentType(forPath: path)
                entries.append(.init(path: path, bytes: dg.bytes, sha256: dg.sha256, contentType: type))
                uploads.append(FileToUpload(path: path, bytes: dg.bytes, sha256: dg.sha256, md5Base64: dg.md5Base64,
                                            contentType: type))
            }
            let started = Timestamps.date(d.startedAt) ?? Date()
            let manifest = Manifest(
                projectNumber: pn, visitID: d.visitID, replaces: d.replaces,
                date: Timestamps.localDay(started, timeZone: timeZone), startedAt: d.startedAt, endedAt: endedAt,
                visitedBy: .init(engineerID: d.engineer.engineerID, name: d.engineer.name), jobType: d.project.jobType,
                address: d.project.address, gps: d.arrivalGPS,
                nullReasons: d.arrivalGPS == nil ? ["gps": d.arrivalGPSNullReason ?? ""] : [:],
                device: d.device, checklistSummary: Manifest.ChecklistSummary(items: checklist.items),
                standinsActive: d.standinsActive, hubProjectLink: pn, files: entries, visitMode: d.mode)
            // Manifest last, then the whole folder appears at once.
            try fs.writeAndSync(PackageJSON.encode(manifest), to: staging.appendingPathComponent(PackageFormat.manifest))
            try fs.rename(staging, to: finalDir)
            let pkg = AssembledPackage(visitID: d.visitID, projectNumber: pn, replaces: d.replaces, directory: finalDir,
                                       manifest: manifest, files: uploads)
            var fields: [String: JSONValue] = ["files": .number(Double(uploads.count)),
                                               "bytes": .number(Double(pkg.totalBytes))]
            if let f = v2.captureFeatures { fields["capture_features"] = .string(f.map(\.rawValue).joined(separator: ",")) }
            log?.log(.packageAssembled, visitID: d.visitID, projectNumber: pn, fields: fields)
            return pkg
        } catch let e as AssembleError {
            try? fs.remove(staging)
            throw e
        } catch {
            try? fs.remove(staging)
            throw session.store.logWriteFailure(error, visitID: d.visitID, projectNumber: pn)
        }
    }

    /// Re-read a package written earlier (after an app restart). Fails if any file no longer matches its manifest.
    static func loadExisting(_ dir: URL, visitID: String, projectNumber: String, replaces: String?,
                             fs: FileSystem) throws -> AssembledPackage {
        let manifest = try JSONDecoder().decode(Manifest.self, from: fs.read(dir.appendingPathComponent(PackageFormat.manifest)))
        var uploads: [FileToUpload] = []
        for e in manifest.files {
            let dg = try FileDigests.of(file: dir.appendingPathComponent(e.path), fileSystem: fs)
            guard dg.sha256 == e.sha256, dg.bytes == e.bytes else { throw AssembleError.fileMissing(e.path) }
            uploads.append(FileToUpload(path: e.path, bytes: e.bytes, sha256: e.sha256, md5Base64: dg.md5Base64,
                                        contentType: e.contentType))
        }
        return AssembledPackage(visitID: visitID, projectNumber: projectNumber, replaces: replaces, directory: dir,
                                manifest: manifest, files: uploads)
    }

    /// checklist.json from the downloaded items plus what the engineer recorded. Items without progress are not_done.
    /// An item the visit mode made optional (`mode_scope`) that the engineer did not do is written as closed with a
    /// reason that names the mode ("Not needed for a structure-only visit"), never as a silent gap. What the engineer
    /// did or closed anyway is written as recorded.
    public static func checklistFile(_ d: VisitDraft) -> ChecklistFile {
        let items = d.checklist.map { e -> ChecklistFile.Item in
            var p = d.progress[e.id] ?? ItemProgress()
            if let scope = e.modeScope,
               p.status == .notDone || (p.status == .closedWithReason && !NullReason.isValid(p.reason)) {
                p.status = .closedWithReason; p.reason = d.notNeededReason(scope)
            }
            return .init(id: e.id, source: e.source, section: e.section, title: e.title, how: e.how,
                         required: e.required, status: p.status, reason: p.reason, captures: p.captures,
                         modeScope: e.modeScope,
                         closedByPins: p.status == .closedWithReason ? p.closedByPins : nil)
        }
        return ChecklistFile(projectNumber: d.project.projectNumber ?? "", visitID: d.visitID, jobType: d.project.jobType,
                             standardListVersion: d.standardListVersion, questionSetID: d.questions?.questionSetID,
                             fable: d.fable, items: items)
    }

    /// site_answers.json. Always written: with no questions, question_set_id is null and answers are empty.
    public static func siteAnswersFile(_ d: VisitDraft) -> SiteAnswersFile {
        SiteAnswersFile(projectNumber: d.project.projectNumber ?? "", questionSetID: d.questions?.questionSetID,
                        visitID: d.visitID, answers: d.questions == nil ? [] : d.answers)
    }
}

/// The v2 parts of a package as they are written (docs/PACKAGE_SCHEMA.md §7, D-30: only in new files), shared by the
/// assembler and the checker so both see the same records.
public struct V2Package: Equatable, Sendable {
    /// Reason given to a photo or note without an AR position when the package uses the shared scan frame (every
    /// photo and note then needs an entry in capture_v2.json, docs/PACKAGE_SCHEMA.md §7.6).
    public static let noPositionRecordedReason = "No AR camera position was recorded for this capture"

    /// capture_v2.json entries by photo ID (only photos in the package).
    public var photoPositions: [String: V2Position]
    /// capture_v2.json entries by note ID (only notes in the package).
    public var notePositions: [String: V2Position]
    /// scan_frames.json, with the package's project number and visit ID; nil when the visit has no frames.
    public var scanFrames: ScanFramesFile?
    /// `capture_features` in the order mesh, video, scan_frame; nil when the package has no v2 additions.
    public var captureFeatures: [CaptureFeature]?
    /// capture_v2.json; nil when the package has no v2 additions (a plain v0.1 package).
    public var captureV2: CaptureV2File?

    public init(_ d: VisitDraft, projectNumber: String) {
        var frames: ScanFramesFile?
        if let f = d.scanFrames, !f.frames.isEmpty {
            frames = f
            frames?.projectNumber = projectNumber
            frames?.visitID = d.visitID
        }
        let photoIDs = d.photos.map(\.id), noteIDs = d.notes.map(\.id)
        var photos = d.v2Positions.filter { photoIDs.contains($0.key) }
        var notes = d.v2Positions.filter { noteIDs.contains($0.key) }
        let usesFrames = frames != nil || !photos.isEmpty || !notes.isEmpty
        if usesFrames {
            let r = Self.noPositionRecordedReason
            let none = V2Position(scanPose: nil, position: nil, nullReasons: ["scan_pose": r, "position": r])
            for id in photoIDs where photos[id] == nil { photos[id] = none }
            for id in noteIDs where notes[id] == nil { notes[id] = none }
        }
        var features: [CaptureFeature] = []
        if !d.meshes.isEmpty { features.append(.mesh) }
        if !d.videos.isEmpty { features.append(.video) }
        if usesFrames { features.append(.scanFrame) }
        self.photoPositions = photos; self.notePositions = notes; self.scanFrames = frames
        self.captureFeatures = features.isEmpty ? nil : features
        self.captureV2 = features.isEmpty ? nil
            : CaptureV2File(projectNumber: projectNumber, visitID: d.visitID, captureFeatures: features,
                            photos: photos, notes: notes)
    }
}
