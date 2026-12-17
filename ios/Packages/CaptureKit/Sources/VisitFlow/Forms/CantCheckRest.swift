import CaptureModels
import Foundation

// UX-S7: "Can't check the rest": when the rest of a form can't be seen (finished walls, no attic access), one reason
// closes every value still empty, instead of tapping "Can't check" and typing a reason on each field. Values already
// entered are kept; the engineer can still change any field before saving.

extension FieldInput {
    /// Empty and not "can't check" yet: mark it "can't check" with this reason. True when it changed.
    @discardableResult
    public mutating func cantCheckIfEmpty(_ reason: String) -> Bool {
        guard !cantCheck, value == nil else { return false }
        cantCheck = true; self.reason = reason
        return true
    }
}

/// A form with several value fields that can all be closed with one reason.
public protocol CantCheckRestForm {
    /// Mark every empty value "can't check" with `reason`. Returns how many fields changed.
    mutating func cantCheckTheRest(_ reason: String) -> Int
}

public enum CantCheckRest {
    /// Ready-made reasons for the whole rest of a form.
    public static let reasons = ["Covered by finishes, can't see", "No access", "Out of reach", "Not present",
                                 "Owner did not allow"]
    public static let buttonTitle = "Can't check the rest"
}

extension FloorForm: CantCheckRestForm {
    public mutating func cantCheckTheRest(_ r: String) -> Int {
        [levelFt.cantCheckIfEmpty(r), ceilingHeightFt.cantCheckIfEmpty(r), floorDepthIn.cantCheckIfEmpty(r),
         roofSlopeInPerFt.cantCheckIfEmpty(r)].filter { $0 }.count
    }
}

extension WallTypeForm: CantCheckRestForm {
    public mutating func cantCheckTheRest(_ r: String) -> Int {
        [thicknessIn.cantCheckIfEmpty(r), includesFinishes.cantCheckIfEmpty(r), studWidthIn.cantCheckIfEmpty(r),
         studDepthIn.cantCheckIfEmpty(r)].filter { $0 }.count
    }
}

extension OpeningForm: CantCheckRestForm {
    public mutating func cantCheckTheRest(_ r: String) -> Int {
        [offsetFt.cantCheckIfEmpty(r), widthFt.cantCheckIfEmpty(r), heightFt.cantCheckIfEmpty(r),
         sillHeightFt.cantCheckIfEmpty(r)].filter { $0 }.count
    }
}

extension MemberForm: CantCheckRestForm {
    public mutating func cantCheckTheRest(_ r: String) -> Int {
        [nominal.cantCheckIfEmpty(r), widthIn.cantCheckIfEmpty(r), depthIn.cantCheckIfEmpty(r),
         plies.cantCheckIfEmpty(r), spacingIn.cantCheckIfEmpty(r), spanFt.cantCheckIfEmpty(r),
         direction.cantCheckIfEmpty(r), speciesGrade.cantCheckIfEmpty(r), condition.cantCheckIfEmpty(r)]
            .filter { $0 }.count
    }
}

extension FoundationForm: CantCheckRestForm {
    public mutating func cantCheckTheRest(_ r: String) -> Int {
        [type.cantCheckIfEmpty(r), footingWidthIn.cantCheckIfEmpty(r), footingDepthIn.cantCheckIfEmpty(r),
         stemWallHeightIn.cantCheckIfEmpty(r), stemWallThicknessIn.cantCheckIfEmpty(r),
         crawlSpaceHeightIn.cantCheckIfEmpty(r), slabThicknessIn.cantCheckIfEmpty(r),
         sillPlateWidthIn.cantCheckIfEmpty(r), sillPlateDepthIn.cantCheckIfEmpty(r),
         anchorBoltDiameterIn.cantCheckIfEmpty(r), anchorBoltSpacingIn.cantCheckIfEmpty(r),
         anchorBoltEdgeDistanceIn.cantCheckIfEmpty(r)].filter { $0 }.count
    }
}

extension SheathingForm: CantCheckRestForm {
    public mutating func cantCheckTheRest(_ r: String) -> Int {
        [material.cantCheckIfEmpty(r), thicknessIn.cantCheckIfEmpty(r)].filter { $0 }.count
    }
}

extension ChimneyForm: CantCheckRestForm {
    public mutating func cantCheckTheRest(_ r: String) -> Int {
        [material.cantCheckIfEmpty(r), planWidthFt.cantCheckIfEmpty(r), planDepthFt.cantCheckIfEmpty(r),
         heightAboveRoofFt.cantCheckIfEmpty(r), condition.cantCheckIfEmpty(r)].filter { $0 }.count
    }
}

extension RoofingForm: CantCheckRestForm {
    public mutating func cantCheckTheRest(_ r: String) -> Int {
        [material.cantCheckIfEmpty(r), layers.cantCheckIfEmpty(r), roofSheathing.cantCheckIfEmpty(r)].filter { $0 }.count
    }
}

extension GroundSlopeForm: CantCheckRestForm {
    public mutating func cantCheckTheRest(_ r: String) -> Int {
        [direction.cantCheckIfEmpty(r), dropFt.cantCheckIfEmpty(r), overDistanceFt.cantCheckIfEmpty(r)].filter { $0 }.count
    }
}
