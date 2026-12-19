import CaptureModels
import Foundation

// C-09 Correcting a sealed visit: a new visit with a new ID that `replaces` the old one. Values carried over keep
// their original who/when (and get `carried_from_visit`); values the engineer edits become new (see
// `FormSaver.save`, which writes nothing when a carried record is unchanged).

/// Starts a correction on disk. Wired by the app to Agent A's `startCorrection(from:newVisitID:in:)`, which copies
/// the old visit's records and files and marks every carried value.
public protocol CorrectionStarting {
    func startCorrection(from visitID: String, newVisitID: String) throws -> VisitWriter
}

public enum Correction {
    public enum Failure: Error, Equatable, Sendable {
        case notSealed
        case wrongResult

        public var message: String {
            switch self {
            case .notSealed: return "Only a finished, locked visit can be corrected. Keep editing this one instead."
            case .wrongResult: return "The correction couldn't be set up. The original visit is unchanged."
            }
        }
    }

    public static let explanation = "A correction is a new visit that replaces this one. Everything is copied over; "
        + "what you don't change keeps who recorded it and when. What you change is recorded as new. The original "
        + "visit stays as it was."

    public static func canCorrect(_ d: VisitDraft) -> Bool { d.state == .sealed }

    @discardableResult
    public static func start(from old: VisitDraft, using starter: CorrectionStarting, now: Date = Date(),
                             newVisitID: String? = nil, log: FlowLog = NoFlowLog()) throws -> VisitWriter {
        guard canCorrect(old) else { throw Failure.notSealed }
        let id = newVisitID ?? Identifiers.newVisitID(date: now)
        let w = try starter.startCorrection(from: old.visitID, newVisitID: id)
        guard w.draft.replaces == old.visitID, w.draft.visitID == id, w.draft.state == .inProgress else {
            throw Failure.wrongResult
        }
        var ctx = ["visit_id": id, "replaces": old.visitID]
        if let pn = old.project.projectNumber { ctx["project_number"] = pn }
        log.log(.visitCorrectionStarted, ctx)
        return w
    }

    /// How many records were carried unchanged vs recorded new in this visit (shown on the correction banner).
    public static func carriedCounts(_ d: VisitDraft) -> (carried: Int, new: Int) {
        var carried = 0, fresh = 0
        func count<V>(_ list: [Record<V>]) {
            for r in list { if r.evidence.carriedFromVisit != nil { carried += 1 } else { fresh += 1 } }
        }
        count(d.floorplan.buildings); count(d.floorplan.floors); count(d.floorplan.wallTypes); count(d.floorplan.walls)
        count(d.floorplan.openings); count(d.floorplan.rooms); count(d.structure.members)
        count(d.structure.foundations); count(d.structure.sheathing); count(d.structure.hardware)
        count(d.structure.chimneys); count(d.structure.roofing); count(d.structure.postSupports)
        count(d.site.groundSlopes)
        count(d.site.propertyLines); count(d.site.nearbyStructures); count(d.site.utilities)
        count(d.measurements.measurements)
        count(d.runs); count(d.sketches)
        return (carried, fresh)
    }
}
