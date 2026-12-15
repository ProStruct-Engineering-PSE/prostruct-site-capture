import CaptureModels
import Foundation

// B-04: check the scanned plan's scale against the tape (risk R-01: RoomPlan's 1-inch accuracy is not proven).
// The engineer tapes an overall length between two wall end points (at least two per building) and types it. We
// compare it with the same distance on the merged plan. Over 1 inch, or 2% of the length if that is larger, is a
// warning (logged as capture.scale_warning). NEEDS DEVICE TEST: real differences on site are unknown.

/// One end of a taped length: an end point of a wall on the plan.
public struct WallPoint: Codable, Equatable, Sendable {
    public var wallID: String
    public var end: WallEnd
    public init(wallID: String, end: WallEnd) { self.wallID = wallID; self.end = end }
}

public struct ScaleCheckResult: Equatable, Sendable {
    public var tapedFt: Double
    public var planLengthFt: Double
    /// Taped minus plan, inches (positive: the plan is short).
    public var differenceIn: Double
    /// The allowed difference for this length: max(1 in, 2% of the taped length).
    public var limitIn: Double
    public var isWarning: Bool { abs(differenceIn) > limitIn }

    public var message: String {
        let diff = Units.inchesText(abs(differenceIn))
        let way = differenceIn > 0 ? "shorter" : "longer"
        if differenceIn == 0 { return "Plan matches the tape." }
        return isWarning
            ? "The plan is \(diff) \(way) than the tape (limit \(Units.inchesText(limitIn))). Check the tape, or rescan."
            : "The plan is \(diff) \(way) than the tape: within the limit."
    }
}

public enum ScaleCheckError: Error, Equatable, Sendable {
    case unknownWall(String)
    case samePoint
    case entry(EntryProblem)
}

public enum ScaleCheck {
    public static let minLimitIn = 1.0
    public static let fractionLimit = 0.02

    /// Allowed difference for a length.
    public static func limitIn(forFeet ft: Double) -> Double { max(minLimitIn, fractionLimit * ft * 12) }

    /// Compare a taped length with the plan distance between two points.
    public static func evaluate(tapedFt: Double, from a: PlanPoint, to b: PlanPoint) -> ScaleCheckResult {
        let plan = Units.storeFeet(hypot(b.xFt - a.xFt, b.yFt - a.yFt))
        let diff = Units.storeInches((tapedFt - plan) * 12)
        return ScaleCheckResult(tapedFt: tapedFt, planLengthFt: plan, differenceIn: diff == 0 ? 0 : diff,
                                limitIn: Units.storeInches(limitIn(forFeet: tapedFt)))
    }

    public static func point(_ p: WallPoint, in walls: [Record<WallValues>]) throws -> PlanPoint {
        guard let w = walls.first(where: { $0.id == p.wallID }) else { throw ScaleCheckError.unknownWall(p.wallID) }
        return p.end == .start ? w.values.start : w.values.end
    }

    /// The tape-check record (kind tape_check) for measurements.json, with plan_length_ft and difference_in. Logs
    /// capture.scale_warning when over the limit (IDs and numbers only). `wallID` is the wall the tape ran along, if
    /// any; `from`/`to` describe the ends in words. Returns the record and the result to show.
    public static func record(tapedText: String, from a: WallPoint, to b: WallPoint, fromText: String, toText: String,
                              wallID: String?, buildingID: String, engineerID: String, recordedAt: String,
                              photos: [String] = [], notes: [String] = [], note: String? = nil,
                              in draft: VisitDraft,
                              sink: CaptureEventSink? = nil) throws -> (Record<MeasurementValues>, ScaleCheckResult) {
        let taped: Double
        switch MeasurementEntry.feet(tapedText) {
        case .success(let v): taped = v
        case .failure(let p): throw ScaleCheckError.entry(p)
        }
        let walls = draft.floorplan.walls
        if let w = wallID, !walls.contains(where: { $0.id == w }) { throw ScaleCheckError.unknownWall(w) }
        let pa = try point(a, in: walls), pb = try point(b, in: walls)
        guard pa != pb else { throw ScaleCheckError.samePoint }
        let result = evaluate(tapedFt: taped, from: pa, to: pb)
        let id = Identifiers.next(prefix: .measurement, existing: draft.measurements.measurements.map(\.id))
        var r = Record(id: id,
                       values: MeasurementValues(kind: .tapeCheck, lengthFt: taped, from: fromText, to: toText,
                                                 wallID: wallID, buildingID: buildingID, usedFor: [buildingID],
                                                 planLengthFt: result.planLengthFt, differenceIn: result.differenceIn),
                       evidence: Evidence(method: .measured, methodByField: ["plan_length_ft": .scan], photos: photos,
                                          notes: notes, recordedBy: engineerID, recordedAt: recordedAt, note: note))
        EvidenceRules.reconcile(&r)
        if result.isWarning {
            CaptureEvents.record(.captureScaleWarning, [
                "measurement_id": id, "building_id": buildingID, "taped_ft": "\(taped)",
                "plan_length_ft": "\(result.planLengthFt)", "difference_in": "\(result.differenceIn)",
                "limit_in": "\(result.limitIn)",
            ], to: sink)
        }
        return (r, result)
    }

    /// Recompute plan_length_ft and difference_in of saved tape checks after the plan changed (a new merge).
    /// `points` gives, per measurement ID, the two wall points it was taped between (kept by the app).
    public static func refresh(_ checks: [Record<MeasurementValues>], points: [String: (WallPoint, WallPoint)],
                               walls: [Record<WallValues>], sink: CaptureEventSink? = nil) -> [Record<MeasurementValues>] {
        checks.compactMap { m in
            guard m.values.kind == .tapeCheck, let taped = m.values.lengthFt, let (a, b) = points[m.id],
                  let pa = try? point(a, in: walls), let pb = try? point(b, in: walls) else { return nil }
            let res = evaluate(tapedFt: taped, from: pa, to: pb)
            guard res.planLengthFt != m.values.planLengthFt || res.differenceIn != m.values.differenceIn else { return nil }
            var r = m
            r.values.planLengthFt = res.planLengthFt; r.values.differenceIn = res.differenceIn
            if r.evidence.method != .scan { r.evidence.methodByField["plan_length_ft"] = .scan }
            EvidenceRules.reconcile(&r)
            if res.isWarning {
                CaptureEvents.record(.captureScaleWarning, [
                    "measurement_id": m.id, "plan_length_ft": "\(res.planLengthFt)",
                    "difference_in": "\(res.differenceIn)", "limit_in": "\(res.limitIn)",
                ], to: sink)
            }
            return r
        }
    }
}
