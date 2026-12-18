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
    /// ADUs and additions are usually drawn as foundation and framing plans only.
    public static func suggested(for jobType: JobType) -> VisitMode {
        switch jobType {
        case .adu, .addition: return .structureOnly
        case .garageConversion, .remodel: return .full
        }
    }

    /// The header over everything a mode made optional (steps in the step list, cards on a step).
    public static let optionalHeader = "Optional for this visit"
}

/// Why a checklist item is not required in this visit. Written to `checklist.json` as `mode_scope`.
public enum ModeScope: String, Codable, Sendable {
    /// The visit mode made this item optional (it is required in a full visit).
    case optionalForMode = "optional_for_mode"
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

    /// The checklist as the mode sees it: items the mode makes optional get `required = false` and
    /// `modeScope = .optionalForMode`; everything else is as in a full visit. Running it again with another mode
    /// moves items back (an item with a `modeScope` was required before), so nothing is lost by changing mode.
    public static func apply(_ mode: VisitMode, to items: [ChecklistEntry]) -> [ChecklistEntry] {
        items.map { item in
            var i = item
            let requiredInFull = item.required || item.modeScope != nil
            if requiredInFull && isOptional(item, in: mode) {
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

    /// Items the mode made optional that the engineer has not done or closed ("not needed for this visit").
    public var notNeededItemIDs: [String] {
        checklist.filter { $0.modeScope != nil && (progress[$0.id]?.status ?? .notDone) == .notDone }.map(\.id)
    }

    /// Does this visit have at least one saved room scan? (Part D asks this to choose between placing framing on the
    /// scanned plan and on the not-to-scale sketch.)
    public var hasRoomScan: Bool { !scannedRooms.isEmpty }
}
