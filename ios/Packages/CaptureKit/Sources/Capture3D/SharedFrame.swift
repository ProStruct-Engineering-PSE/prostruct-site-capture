import CaptureModels
import FloorPlan
import Foundation

// The three ways to tie an AR session's frame to a building (docs/V2_ARCHITECTURE.md §4.4). NEEDS DEVICE TEST: how
// well real reference points and relocalisation line up on site is unknown until Talha tries it (V-T08..V-T10).

/// One point found both in the live AR view and on the plan.
public struct ReferencePair3D: Codable, Equatable, Sendable {
    /// Words shown to the engineer (e.g. "W-1 start"); never logged.
    public var label: String
    /// Metres in the building frame (plan x, y; z above the first floor's level).
    public var building: Vec3
    /// Metres in the AR session frame (ARKit: y up; the plan view is (X, -Z)).
    public var session: Vec3
    public init(label: String, building: Vec3, session: Vec3) {
        self.label = label; self.building = building; self.session = session
    }
}

public enum SharedFrame {
    /// Two or more pairs → a `two_point` tie. The turn and the sideways shift come from v1 `FloorAlignment.solve` on
    /// (X, -Z) vs (x, y); the vertical shift is the mean of (z - Y). Throws `AlignmentError` (v1): too few points,
    /// points closer than `minSpanM`, or a misfit over `toleranceM`, where the misfit of each point counts its height
    /// too when `verticalTied`. `residual_in` stores the worst misfit.
    public static func solveTwoPoint(_ pairs: [ReferencePair3D], buildingID: String, verticalTied: Bool = true,
                                     toleranceM: Double = FloorAlignment.defaultToleranceM,
                                     minSpanM: Double = FloorAlignment.defaultMinSpanM) throws -> FrameTie {
        let flat = pairs.map {
            ReferencePair(label: $0.label, reference: Vec2($0.building.x, $0.building.y),
                          other: WorldTransform.planPoint(x: $0.session.x, z: $0.session.z))
        }
        let fit = try FloorAlignment.solve(flat, toleranceM: toleranceM, minSpanM: minSpanM)
        var shiftZ = 0.0
        var worst = fit.maxResidualM
        if verticalTied {
            shiftZ = pairs.map { $0.building.z - $0.session.y }.reduce(0, +) / Double(pairs.count)
            worst = 0
            for (pair, flatPair) in zip(pairs, flat) {
                let plan = fit.transform.apply(flatPair.other).distance(to: flatPair.reference)
                let vertical = pair.session.y + shiftZ - pair.building.z
                worst = max(worst, (plan * plan + vertical * vertical).squareRoot())
            }
            if worst > toleranceM { throw AlignmentError.residualTooLarge(maxResidualM: worst, toleranceM: toleranceM) }
        }
        return FrameTie(buildingID: buildingID, method: .twoPoint,
                        transformM: FrameMath.tieMatrix(plan: fit.transform, verticalShiftM: shiftZ),
                        verticalTied: verticalTied, residualIn: Units.storeInches(worst / 0.0254),
                        referencePointCount: pairs.count, viaFrameID: nil)
    }

    /// The building's reference RoomPlan session: the v1 origin transform (the plan merge's move putting the origin
    /// corner at (0, 0) with the chosen wall along +x). `floorYM` = RoomPlan's floor height in that session; nil =
    /// not tied vertically.
    public static func referenceTie(buildingID: String, origin: Transform2D, floorYM: Double?) -> FrameTie {
        FrameTie(buildingID: buildingID, method: .referenceFrame,
                 transformM: FrameMath.tieMatrix(plan: origin, verticalShiftM: -(floorYM ?? 0)),
                 verticalTied: floorYM != nil, residualIn: nil, referencePointCount: nil, viaFrameID: nil)
    }

    /// After relocalising with the saved world map of `viaFrameID`: the new session is in that frame, so the tie is
    /// the same, method world_map.
    public static func worldMapTie(copying via: FrameTie, viaFrameID: String) -> FrameTie {
        FrameTie(buildingID: via.buildingID, method: .worldMap, transformM: via.transformM,
                 verticalTied: via.verticalTied, residualIn: nil, referencePointCount: nil, viaFrameID: viaFrameID)
    }
}
