import Foundation

// Visit modes (round 3, Part B). The mode says what kind of visit this is, so the checklist asks for what the
// office will really draw from it. It is chosen when the visit starts (a default is suggested from the job type,
// the engineer changes it with one tap), journaled with the visit, and written to `manifest.json` as `visit_mode`.
//
// ONE rule decides what a mode makes optional: `VisitModeRules.isOptional`. Everything else (step list, progress,
// review gate, package) reads the checklist that rule produced, never the mode itself.

/// What kind of visit this is.
public enum VisitMode: String, Codable, CaseIterable, Sendable {
    /// Everything: no drawings of the house exist yet. The mode of every package written before modes existed.
    case full
    /// Foundation, framing, roof structure, damage and the job-type extras. Room scans, site plan, utilities and
    /// floor levels are optional.
    case structureOnly = "structure_only"
    /// Drawings of the house already exist; the engineer checks them on site. Room scans are optional.
    case verifyDrawings = "verify_drawings"

    /// The name on the picker.
    public var label: String {
        switch self {
        case .full: return "Everything"
        case .structureOnly: return "Structure only"
        case .verifyDrawings: return "Check existing drawings"
        }
    }

    /// One short help line under the name.
    public var help: String {
        switch self {
        case .full: return "No drawings of this house yet: rooms, structure, site and utilities."
        case .structureOnly: return "Foundation, framing, roof and damage. Rooms, site and utilities are optional."
        case .verifyDrawings: return "Drawings exist: check them on site. Room scans are optional."
        }
    }

    /// The reason written in the package for an item this mode made optional and the engineer did not do.
    /// It names the mode, so a reader can tell "not needed" from "missed".
    public var notNeededReason: String {
        switch self {
        case .full: return "Not needed for this visit"
        case .structureOnly: return "Not needed for a structure-only visit"
        case .verifyDrawings: return "Not needed for a check-existing-drawings visit"
        }
    }

    /// The mode shown first on the start screen. Only a suggestion: the engineer picks.
    /// ADUs and additions are usually drawn as foundation and framing plans only. A deck or a retaining wall needs
    /// no rooms, floor levels or utilities either (D-JT-6). Legalization shows the whole house as built: everything.
    public static func suggested(for jobType: JobType) -> VisitMode {
        switch jobType {
        case .adu, .addition, .deckPatioPorch, .retainingWall: return .structureOnly
        case .garageConversion, .remodel, .additionRemodel, .lbwr, .legalization: return .full
        }
    }

    /// The header over everything a mode made optional (steps in the step list, cards on a step).
    public static let optionalHeader = "Optional for this visit"
}

/// Why a checklist item is not required in this visit. Written to `checklist.json` as `mode_scope`.
public enum ModeScope: String, Codable, Sendable {
    /// The visit mode made this item optional (it is required in a full visit).
    case optionalForMode = "optional_for_mode"
    /// The job type made this item optional: a deck-only or retaining-wall-only visit does not need it (D-JT-6).
    /// Holds in every visit mode, and wins over `optionalForMode` when both apply.
    case optionalForJobType = "optional_for_job_type"
}

/// D-JT-6: the one place that decides what a job type makes optional. A deck, patio or porch, or a retaining wall, is
/// outside the house: the house's rooms, walls, floors, framing, foundation, roof and utilities are not needed (the
/// job type's own extras ask for the deck's or the wall's framing and footings). Never hidden: such an item stays in the
/// checklist with `mode_scope: "optional_for_job_type"`, and the package says "Not needed for a ... visit" when the
/// engineer did not do it. The validator keeps a copy of these tables (test_visit_modes.py checks they match).
public enum JobTypeRules {
    /// Standard sections a deck/patio/porch or retaining-wall visit does not need.
    public static let outsideOnlySections: Set<String> = [
        "Rooms", "Walls", "Wall types", "Floors", "Framing", "Foundation", "Lateral", "Roof", "Utilities",
    ]
    /// Single items outside those sections a deck visit does not need: the two tape checks (they check a room scan).
    /// The outside wall finish (BLD-4) stays: the ledger is fixed through it.
    public static let deckOptionalItemIDs: Set<String> = ["BLD-3"]
    /// A retaining-wall visit does not need the tape checks or the house's outside wall finish either.
    public static let retainingWallOptionalItemIDs: Set<String> = ["BLD-3", "BLD-4"]

    /// The items a job type makes optional, as (sections, item IDs); nil when it makes none optional.
    public static func scope(_ jobType: JobType?) -> (sections: Set<String>, itemIDs: Set<String>)? {
        switch jobType {
        case .deckPatioPorch: return (outsideOnlySections, deckOptionalItemIDs)
        case .retainingWall: return (outsideOnlySections, retainingWallOptionalItemIDs)
        default: return nil
        }
    }

    /// Does the job type make this item optional? Only standard items, like a visit mode: an office (plan gen)
    /// question, a Fable item, and a standard item that plan gen or Fable also asked for, stay as they are.
    public static func isOptional(_ item: ChecklistEntry, for jobType: JobType?) -> Bool {
        guard let s = scope(jobType), item.source == .standard, item.alsoAskedBy.isEmpty else { return false }
        return s.sections.contains(item.section) || s.itemIDs.contains(item.id)
    }

    /// The reason written for an item the job type made optional and the engineer did not do.
    public static func notNeededReason(_ jobType: JobType) -> String {
        switch jobType {
        case .deckPatioPorch: return "Not needed for a deck/patio/porch visit"
        case .retainingWall: return "Not needed for a retaining wall visit"
        default: return "Not needed for this job type"
        }
    }

    /// Every reason a job type writes (to tell them from the engineer's own reasons).
    public static var allNotNeededReasons: Set<String> { Set(JobType.allCases.map(notNeededReason)) }
}

/// The one place that decides what each mode makes optional.
public enum VisitModeRules {
    /// Checklist sections that only make sense with a room scan (the scanned floor plan).
    public static let scanSections: Set<String> = ["Rooms", "Walls", "Wall types"]
    /// Single items outside those sections that compare against the scanned plan (BLD-3: the two tape checks).
    public static let scanItemIDs: Set<String> = ["BLD-3"]
    /// Sections a structure-only visit does not need on top of the scan ones: floor levels, site plan, utilities.
    public static let structureOnlyExtraSections: Set<String> = ["Floors", "Site", "Utilities"]

    /// Items inside an optional section that stay needed all the same. FL-2 (plate height per floor) sits in
    /// "Floors" but is a structure fact the plan generator asks for, so a structure-only visit still records it.
    public static let alwaysNeededItemIDs: Set<String> = ["FL-2"]

    /// Standard checklist sections the mode makes optional. Job-type extras have their own sections ("ADU",
    /// "Garage conversion", "Addition", "Remodel") and are never in here.
    public static func optionalSections(_ mode: VisitMode) -> Set<String> {
        switch mode {
        case .full: return []
        case .structureOnly: return scanSections.union(structureOnlyExtraSections)
        case .verifyDrawings: return scanSections
        }
    }

    /// Does the mode make this item optional? Only standard items can be: an office (plan gen) question, a Fable
    /// item, and a standard item that plan gen or Fable also asked for, stay as they are in every mode.
    public static func isOptional(_ item: ChecklistEntry, in mode: VisitMode) -> Bool {
        guard mode != .full, item.source == .standard, item.alsoAskedBy.isEmpty,
              !alwaysNeededItemIDs.contains(item.id) else { return false }
        return optionalSections(mode).contains(item.section) || scanItemIDs.contains(item.id)
    }

    /// The checklist as the mode (and the job type) sees it: items the job type makes optional get
    /// `required = false` and `modeScope = .optionalForJobType` (D-JT-6); other items the mode makes optional get
    /// `required = false` and `modeScope = .optionalForMode`; everything else is as in a full visit. Running it again
    /// with another mode moves items back (an item with a `modeScope` was required before), so nothing is lost by
    /// changing mode. `jobType` nil: the mode alone decides (as before job types made anything optional).
    public static func apply(_ mode: VisitMode, jobType: JobType? = nil, to items: [ChecklistEntry]) -> [ChecklistEntry] {
        items.map { item in
            var i = item
            let requiredInFull = item.required || item.modeScope != nil
            if requiredInFull && JobTypeRules.isOptional(item, for: jobType) {
                i.required = false; i.modeScope = .optionalForJobType
            } else if requiredInFull && isOptional(item, in: mode) {
                i.required = false; i.modeScope = .optionalForMode
            } else {
                i.required = requiredInFull; i.modeScope = nil
            }
            return i
        }
    }
}

extension VisitDraft {
    /// The visit's mode. Visits saved before modes existed have none: they are full visits.
    public var mode: VisitMode { visitMode ?? .full }

    /// Is this checklist item required in this visit? `fallback` when the list has no such item.
    /// Steps and the review gate ask this before insisting on something only that item needs (e.g. two tape
    /// checks per building for BLD-3), so a mode that makes the item optional also drops the extra demand.
    public func isRequired(_ itemID: String, else fallback: Bool = true) -> Bool {
        checklist.first { $0.id == itemID }?.required ?? fallback
    }

    /// The "not needed" reason for an item with this scope: the mode's, or the job type's (D-JT-6).
    public func notNeededReason(_ scope: ModeScope) -> String {
        switch scope {
        case .optionalForMode: return mode.notNeededReason
        case .optionalForJobType: return JobTypeRules.notNeededReason(project.jobType)
        }
    }

    /// The "not needed" reason for a checklist item, or nil when neither the mode nor the job type made it optional.
    public func notNeededReason(forItem id: String) -> String? {
        checklist.first { $0.id == id }?.modeScope.map(notNeededReason)
    }

    /// Every reason a mode or a job type writes for "not needed" (never the engineer's own).
    public static var allNotNeededReasons: Set<String> {
        Set(VisitMode.allCases.map(\.notNeededReason)).union(JobTypeRules.allNotNeededReasons)
    }

    /// Items the mode made optional that the engineer has not done or closed ("not needed for this visit").
    public var notNeededItemIDs: [String] {
        checklist.filter { $0.modeScope != nil && (progress[$0.id]?.status ?? .notDone) == .notDone }.map(\.id)
    }

    /// Does this visit have at least one saved room scan? (Part D asks this to choose between placing framing on the
    /// scanned plan and on the not-to-scale sketch.)
    public var hasRoomScan: Bool { !scannedRooms.isEmpty }
}
