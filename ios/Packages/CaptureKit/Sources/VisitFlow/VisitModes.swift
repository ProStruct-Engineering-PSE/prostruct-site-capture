import CaptureModels
import Foundation

// Visit modes in the visit flow (round 3, Part B). What a mode makes optional is decided in ONE place,
// `VisitModeRules` (CaptureModels/VisitMode.swift); this file only turns that into the step list, the mode picker's
// rows, changing the mode during a visit, and the review's "not needed" line.

/// The steps of a visit in one mode: the ones to work through, and the ones the mode made optional.
public struct StepPlan: Equatable, Sendable {
    /// Steps to work through, in order. Review is always the last one.
    public var required: [VisitStep]
    /// Steps shown under "Optional for this visit": nothing in them is needed to finish.
    public var optional: [VisitStep]
    /// Every step of the mode: the required ones, then the optional ones.
    public var all: [VisitStep] { required + optional }
}

extension VisitSteps {
    /// Steps that only exist in some modes. Every step listed in `VisitStep.allCases` and not named here is used in
    /// every mode.
    ///
    /// "Check drawings" (Part C) is the first: only a check-existing-drawings visit has it. The step list, "Step n of
    /// N", Next, the progress bar and the review all read `steps(for:)`, so nothing else needs to know.
    static let onlyInModes: [VisitStep: Set<VisitMode>] = [.drawings: [.verifyDrawings]]

    /// Steps the mode makes optional as a whole: every standard item they hold is optional in that mode
    /// (`VisitModeRulesTests` checks this table against `VisitModeRules.isOptional` for every job type).
    /// Site is not in the list for a structure-only visit: its site-plan cards are optional, but the work-area
    /// photos and the ADU extras on that step are still needed.
    static func optionalSteps(_ mode: VisitMode) -> Set<VisitStep> {
        switch mode {
        case .full: return []
        case .structureOnly: return [.rooms, .wallTypes, .utilities, .measurements]
        case .verifyDrawings: return [.rooms, .wallTypes, .measurements]
        }
    }

    /// The step list for a mode. Pure: depends on the mode and the v2 setting only.
    ///
    /// D-V2M-1: "3D scans and video" is there only with the setting "3D scans and video (v2 test)" on, and then it is
    /// an optional step in every mode (listed with the mode's other optional steps, never counted in "Step n of N",
    /// never in the way of Next, never blocking Finish). With the setting off the plan is exactly the one before v2.
    /// D-JT-6: with a job type, the steps that job type makes optional are optional too (a deck visit's Rooms).
    public static func steps(for mode: VisitMode, jobType: JobType? = nil, v2Enabled: Bool = false) -> StepPlan {
        let jobOptional = jobType.map(VisitStep.optionalSteps(for:)) ?? []
        let p = plan(mode, onlyInModes: onlyInModes, optional: optionalSteps(mode).union(jobOptional).union([.scans3D]))
        guard !v2Enabled else { return p }
        return StepPlan(required: p.required.filter { $0 != .scans3D }, optional: p.optional.filter { $0 != .scans3D })
    }

    /// `steps(for:)` with its two tables passed in, so the rule itself can be tested with a step that exists in one
    /// mode only (as Part C's will).
    static func plan(_ mode: VisitMode, onlyInModes: [VisitStep: Set<VisitMode>], optional: Set<VisitStep>) -> StepPlan {
        let used = VisitStep.allCases.filter { onlyInModes[$0]?.contains(mode) ?? true }
        return StepPlan(required: used.filter { !optional.contains($0) }, optional: used.filter(optional.contains))
    }

    /// The step list of a visit.
    public static func plan(_ d: VisitDraft, v2Enabled: Bool = false) -> StepPlan {
        steps(for: d.mode, jobType: d.project.jobType, v2Enabled: v2Enabled)
    }

    /// "Step 3 of 7": where a required step is among the required steps. Nil for an optional step.
    public static func position(of step: VisitStep, in mode: VisitMode, jobType: JobType? = nil) -> (number: Int, of: Int)? {
        let r = steps(for: mode, jobType: jobType).required
        return r.firstIndex(of: step).map { ($0 + 1, r.count) }
    }

    /// The screen title of a step: "Step 3 of 7", or "Optional step".
    public static func positionTitle(of step: VisitStep, in mode: VisitMode, jobType: JobType? = nil) -> String {
        position(of: step, in: mode, jobType: jobType).map { "Step \($0.number) of \($0.of)" } ?? "Optional step"
    }
}

extension VisitStep {
    /// The step after this one in a mode. A required step leads to the next required step (optional steps are never
    /// in the way); an optional step leads to the next optional one, and the last of them back to Review.
    public func next(in mode: VisitMode, jobType: JobType? = nil, v2Enabled: Bool = false) -> VisitStep? {
        let plan = VisitSteps.steps(for: mode, jobType: jobType, v2Enabled: v2Enabled)
        if let i = plan.required.firstIndex(of: self) { return i + 1 < plan.required.count ? plan.required[i + 1] : nil }
        if let i = plan.optional.firstIndex(of: self) { return i + 1 < plan.optional.count ? plan.optional[i + 1] : .review }
        return nil
    }

    /// "Next: Structure →" in a mode.
    public func nextButtonTitle(in mode: VisitMode, v2Enabled: Bool = false) -> String? {
        next(in: mode, v2Enabled: v2Enabled).map { "Next: \($0.title) →" }
    }
}

/// The mode picker (visit-start screen and the visit's own "Visit type" sheet) and changing the mode.
public enum VisitModes {
    public static let pickerTitle = "Visit type"
    /// Under the picker on the start screen.
    public static let pickerFooter = "Suggested from the job type. You can change it during the visit."

    /// One row of the picker.
    public struct Choice: Equatable, Sendable, Identifiable {
        public var mode: VisitMode
        public var title: String
        public var help: String
        /// The one suggested for this job type.
        public var suggested: Bool
        public var id: String { mode.rawValue }
    }

    /// The three choices, in a fixed order, with the suggestion for the job type marked.
    public static func choices(for jobType: JobType?) -> [Choice] {
        let s = jobType.map(VisitMode.suggested(for:))
        return VisitMode.allCases.map { Choice(mode: $0, title: $0.label, help: help($0), suggested: $0 == s) }
    }

    /// The help line under each choice: what the type really makes optional (`VisitModeRules`, `optionalSteps`).
    /// Kept here, next to the step list it describes; `VisitMode.help` in CaptureModels is no longer shown.
    public static func help(_ mode: VisitMode) -> String {
        switch mode {
        case .full:
            return "No drawings of this house yet: rooms, structure, site and utilities."
        case .structureOnly:
            return "Foundation, framing, roof and damage. Optional: room scans, wall types, floor levels, site plan, "
                + "utilities and tape checks."
        case .verifyDrawings:
            return "Drawings exist: check them on site with pins. Optional: room scans, wall types and tape checks."
        }
    }

    /// What changing to `mode` would do, in one plain sentence (shown before the engineer confirms).
    public static func changeSummary(_ d: VisitDraft, to mode: VisitMode) -> String {
        let now = Set(d.checklist.filter(\.required).map(\.id))
        let then = Set(VisitModeRules.apply(mode, jobType: d.project.jobType, to: d.checklist).filter(\.required).map(\.id))
        let added = then.subtracting(now).count, dropped = now.subtracting(then).count
        var parts: [String] = []
        if added > 0 { parts.append("\(added) more item\(added == 1 ? "" : "s") needed") }
        if dropped > 0 { parts.append("\(dropped) item\(dropped == 1 ? "" : "s") become optional") }
        return (parts.isEmpty ? "Nothing changes in what is needed" : parts.joined(separator: ", "))
            + ". Nothing you recorded is deleted."
    }

    /// D-R3-1: the question asked before the visit type changes, or nil when `mode` is already the visit's type.
    /// Buttons: `confirmButton` and Cancel.
    public static func confirmation(_ d: VisitDraft, to mode: VisitMode) -> (title: String, message: String)? {
        guard d.mode != mode || d.visitMode == nil else { return nil }
        return ("Change to \(mode.label)?", changeSummary(d, to: mode))
    }
    public static let confirmButton = "Change"

    /// Change the mode of an open visit. Items move between required and optional; captured data, and what was
    /// recorded against each item, stay. Refused on a finished visit (the store's rule for every change).
    public static func change(_ writer: VisitWriter, to mode: VisitMode, log: FlowLog = NoFlowLog()) throws {
        guard writer.draft.mode != mode || writer.draft.visitMode == nil else { return }
        let from = writer.draft.mode
        try writer.apply(.setVisitMode(mode))
        for c in floorReasonChanges(writer.draft) { try writer.apply(c) }
        try AutoProgress.apply(writer)
        guard from != mode else { return }
        var ctx = ["visit_id": writer.draft.visitID, "from": from.rawValue, "to": mode.rawValue]
        if let pn = writer.draft.project.projectNumber { ctx["project_number"] = pn }
        log.log(.visitModeChanged, ctx)
    }
}

extension VisitModes {
    /// Floor values that are empty with a mode's "not needed" reason (written by the floor form, or by finishing a
    /// visit that was then corrected), brought in step with the visit's mode after it changed. Where the mode no
    /// longer makes floor levels optional (FL-1), that reason is taken off: the value is asked for again and the
    /// review blocks until it is entered or given the engineer's own reason. A package never says "not needed for a
    /// structure-only visit" in a visit that is not one. Where the mode does make them optional, an empty value
    /// with no reason (or another mode's) gets this mode's. Measured values and the engineer's reasons are not touched.
    static func floorReasonChanges(_ d: VisitDraft) -> [VisitChange] {
        let scopedReason = d.notNeededReason(forItem: "FL-1")
        let modeReasons = VisitDraft.allNotNeededReasons
        let fields = Set(FloorValues.valueFields.filter { !FloorValues.optionalValueFields.contains($0) })
        var out: [VisitChange] = []
        for floor in d.floorplan.floors {
            var r = floor
            for f in floor.nullValueFields() where fields.contains(f) {
                let now = floor.evidence.nullReasons[f]
                if let scopedReason {
                    if now == nil || modeReasons.contains(now ?? "") { r.evidence.nullReasons[f] = scopedReason }
                } else if let now, modeReasons.contains(now) {
                    r.evidence.nullReasons[f] = nil
                }
            }
            if r != floor { out.append(.upsertFloor(r)) }
        }
        return out
    }

    /// Floors the building lists that have no record, when the mode made floor details optional (FL-1). The package
    /// must still name every floor (members and walls point at them), so finishing the visit writes each one with
    /// every value empty and the mode's reason: "not needed", never a guess. Returns the changes; empty when the
    /// floor details are required (then the Building step asks for them) or nothing is missing.
    public static func placeholderFloors(_ d: VisitDraft, now: Date) -> [VisitChange] {
        // The same holds when drawing pins closed FL-1 ("floor levels are as drawn"): the floors are written with
        // the pins' own reason, never with a value nobody measured.
        let reason: String
        if let r = d.notNeededReason(forItem: "FL-1") {
            reason = r
        } else if PinClosing.isPinClosed("FL-1", in: d), let r = d.progress["FL-1"]?.reason {
            reason = r
        } else {
            return []
        }
        var out: [VisitChange] = []
        for b in d.floorplan.buildings {
            for f in b.values.floorIDs
            where !d.floorplan.floors.contains(where: { $0.id == f.rawValue && $0.values.buildingID == b.id }) {
                // Only the values every floor record must carry. The later, optional ones (plate height, attic clear
                // height) are left out: not recorded, so no reason is made up for them.
                let always = FloorValues.valueFields.filter { !FloorValues.optionalValueFields.contains($0) }
                let reasons = Dictionary(uniqueKeysWithValues: always.map { ($0, reason) })
                out.append(.upsertFloor(Record(
                    id: f.rawValue,
                    values: FloorValues(buildingID: b.id, levelFt: nil, ceilingHeightFt: nil, floorDepthIn: nil,
                                        roofSlopeInPerFt: nil),
                    evidence: Evidence(method: nil, recordedBy: d.engineer.engineerID, recordedAt: Timestamps.string(now),
                                       nullReasons: reasons))))
            }
        }
        return out
    }
}

extension ReviewModel {
    /// Items the mode made optional that are still open. They are counted in one line, never listed.
    public var notNeeded: [Row] { sections.flatMap(\.rows).filter { $0.item.modeScope != nil && $0.state == .missing } }

    /// "Not needed for this visit: 12 items", or nil when the mode dropped nothing (or all of it was done anyway).
    public var notNeededLine: String? {
        let n = notNeeded.count
        return n == 0 ? nil : "Not needed for this visit: \(n) item\(n == 1 ? "" : "s")"
    }

    /// Required items only: how many are closed (done or with a reason) and how many there are. The progress ring.
    public var requiredProgress: (closed: Int, total: Int) {
        let req = sections.flatMap(\.rows).filter(\.item.required)
        return (req.filter { $0.state != .missing }.count, req.count)
    }
}

/// What the step header shows on the right of the step's title.
public enum StepHeaderBadge: Equatable, Sendable {
    /// Every needed card is done (green tick).
    case done
    /// D-R3-4: a step the visit type made optional, with nothing (or not everything) done. Grey, never a green "Done".
    case optional
    /// Needed cards still open.
    case left(Int)

    public var text: String {
        switch self {
        case .done: return "Done"
        case .optional: return "Optional"
        case .left(let n): return "\(n) left"
        }
    }
}

extension VisitSteps {
    /// The step header's badge, or nil for steps with no count of their own (Review; Check drawings, where a drawing
    /// is never "left to do").
    public static func headerBadge(_ step: VisitStep, in d: VisitDraft) -> StepHeaderBadge? {
        guard step != .review, step != .drawings else { return nil }
        let open = StepTasks.groups(step, in: d).flatMap(\.tasks).filter { $0.required && $0.status.isOpen }.count
        if open > 0 { return .left(open) }
        // "3D scans and video" is optional in every mode (D-V2M-1), whether or not the plan was asked with v2 on.
        if plan(d).optional.contains(step) || step == .scans3D, progress(of: step, in: d).state != .done {
            return .optional
        }
        return .done
    }
}
