import CaptureModels
import Foundation

// Corrections (docs/PACKAGE_SCHEMA.md §1): a correction is a new, complete visit with a new visit ID and
// `replaces` = the old ID. Everything is copied; copied values keep their original recorded_by / recorded_at and get
// carried_from_visit. When the engineer edits a value it loses carried_from_visit and gets the new who/when.

public enum CorrectionError: Error, Equatable, Sendable {
    /// Only a sealed visit can be corrected (an open one is simply edited).
    case originalNotSealed
    case sameVisitID
    /// The original's photos or scans were removed from this iPad ("Free up space"), so a complete correction can't
    /// be made here. `missing` = number of files.
    case originalFilesFreed(missing: Int)
}

/// Start a correction of a sealed visit. Copies every record, photo, note, answer and checklist progress, and the
/// files (photos, audio, scans, merged plans). The new visit starts in progress, with its own arrival to record.
public func startCorrection(from old: VisitSession, newVisitID: String, in store: VisitStore,
                            startedAt: String = Timestamps.string(Date()), engineer: EngineerRef? = nil,
                            device: Manifest.Device? = nil, standinsActive: [String]? = nil) throws -> VisitSession {
    let o = old.draft
    guard o.state == .sealed else { throw CorrectionError.originalNotSealed }
    guard newVisitID != o.visitID else { throw CorrectionError.sameVisitID }
    let from = o.visitID
    var d = VisitDraft(visitID: newVisitID, project: o.project, engineer: engineer ?? o.engineer, replaces: from,
                       startedAt: startedAt, device: device ?? o.device,
                       // The stand-ins active NOW, not those of the original visit.
                       standinsActive: standinsActive ?? StandIn.allCases.filter(\.activeInContract).map(\.rawValue),
                       checklist: o.checklist, standardListVersion: o.standardListVersion, fable: o.fable,
                       questions: o.questions)
    func carry<V>(_ list: [Record<V>]) -> [Record<V>] {
        // A correction of a correction keeps the visit the value first came from (its who/when belong to that visit).
        list.map { var r = $0; r.evidence.carriedFromVisit = r.evidence.carriedFromVisit ?? from; return r }
    }
    d.floorplan = o.floorplan
    d.floorplan.visitID = newVisitID
    d.floorplan.buildings = carry(o.floorplan.buildings); d.floorplan.floors = carry(o.floorplan.floors)
    d.floorplan.wallTypes = carry(o.floorplan.wallTypes); d.floorplan.walls = carry(o.floorplan.walls)
    d.floorplan.openings = carry(o.floorplan.openings); d.floorplan.rooms = carry(o.floorplan.rooms)
    d.structure = o.structure
    d.structure.visitID = newVisitID
    d.structure.members = carry(o.structure.members); d.structure.foundations = carry(o.structure.foundations)
    d.structure.sheathing = carry(o.structure.sheathing); d.structure.hardware = carry(o.structure.hardware)
    d.structure.chimneys = carry(o.structure.chimneys); d.structure.roofing = carry(o.structure.roofing)
    d.structure.postSupports = carry(o.structure.postSupports)
    d.site = o.site
    d.site.visitID = newVisitID
    d.site.groundSlopes = carry(o.site.groundSlopes); d.site.propertyLines = carry(o.site.propertyLines)
    d.site.nearbyStructures = carry(o.site.nearbyStructures); d.site.utilities = carry(o.site.utilities)
    d.measurements = o.measurements
    d.measurements.visitID = newVisitID
    d.measurements.measurements = carry(o.measurements.measurements)
    // Framing placed on the plan is carried like every other record (nil stays nil: nothing was placed).
    d.framingRuns = o.framingRuns.map(carry); d.sketchRooms = o.sketchRooms.map(carry)
    d.framingToCheck = o.framingToCheck
    d.photos = o.photos.map { var p = $0; p.carriedFromVisit = p.carriedFromVisit ?? from; return p }
    d.notes = o.notes.map { var n = $0; n.carriedFromVisit = n.carriedFromVisit ?? from; return n }
    d.answers = o.answers.map { var a = $0; a.carriedFromVisit = a.carriedFromVisit ?? from; return a }
    d.progress = o.progress
    d.scannedRooms = o.scannedRooms
    // The correction is the same kind of visit as the original (its checklist is already scoped for that mode).
    // The engineer can still change it in the correction.
    d.visitMode = o.visitMode
    // Drawing pins come along like records: each keeps who/when and says which visit it was carried from.
    d.drawingPins = o.drawingPins
    for i in (d.drawingPins?.pins ?? []).indices {
        d.drawingPins?.pins[i].carriedFromVisit = o.drawingPins?.pins[i].carriedFromVisit ?? from
    }

    // Files first (each atomic), then the visit that names them.
    let oldFiles = (try? store.fs.allFiles(under: old.visitFolder.appendingPathComponent(VisitFiles.files))) ?? []
    let wanted = VisitFiles.referencedFiles(o)
    // Merged floor plans (floorplan_<floor>.usdz) are optional evidence; photos, audio and room scans are not.
    let optional = Set(FloorID.allCases.map(PackageFormat.floorPlanModel))
    let missing = Set(wanted).subtracting(optional).subtracting(oldFiles)
    guard missing.isEmpty else { throw CorrectionError.originalFilesFreed(missing: missing.count) }
    let copies = oldFiles.filter { wanted.contains($0) }.map { (from: old.fileURL($0), to: $0) }
    let session = try store.create(d, importing: copies)
    store.log?.log(.visitCorrectionStarted, visitID: newVisitID, projectNumber: o.project.projectNumber,
                   fields: ["replaces": .string(from)])
    return session
}

// MARK: editing a carried value

public extension Record {
    /// The engineer re-checked or changed this value: it is now from this visit, by this engineer, now.
    func editedNow(by engineerID: String, at timestamp: String) -> Record {
        var r = self
        r.evidence.carriedFromVisit = nil
        r.evidence.recordedBy = engineerID
        r.evidence.recordedAt = timestamp
        return r
    }
}

public extension SiteAnswer {
    func editedNow(by engineerID: String, at timestamp: String) -> SiteAnswer {
        var a = self
        a.carriedFromVisit = nil
        a.answeredBy = engineerID
        a.answeredAt = timestamp
        return a
    }
}

public extension PhotoMeta {
    /// A re-tagged photo: tags are now this visit's. The image itself keeps its original `taken_at`/`taken_by`.
    func editedNow() -> PhotoMeta {
        var p = self
        p.carriedFromVisit = nil
        return p
    }
}

public extension NoteMeta {
    func editedNow() -> NoteMeta {
        var n = self
        n.carriedFromVisit = nil
        return n
    }
}
