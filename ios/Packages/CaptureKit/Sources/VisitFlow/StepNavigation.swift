import CaptureModels
import Foundation

// UX-S4, S9, S13: moving through the visit without thinking about it.

// MARK: S9 next step and the header count

extension VisitStep {
    /// The step after this one, or nil after Review.
    public var next: VisitStep? {
        let all = Self.allCases
        guard let i = all.firstIndex(of: self), i + 1 < all.count else { return nil }
        return all[i + 1]
    }

    /// "Next: Building setup →"
    public var nextButtonTitle: String? { next.map { "Next: \($0.title) →" } }
}

extension VisitSteps {
    /// "3 of 10 steps done". Steps the visit mode made optional are not counted.
    public static func headline(_ p: [StepProgress]) -> String {
        let counted = p.filter { !$0.optionalForMode }
        return "\(counted.filter { $0.state == .done }.count) of \(counted.count) steps done"
    }
}

// MARK: S4 GPS on arrival, automatically

public enum ArrivalGPS {
    public enum Status: Equatable, Sendable {
        /// Nothing recorded and not trying yet.
        case waiting
        case locating
        case recorded(accuracyM: Int)
        /// Saved without GPS, with this reason.
        case noGPS(String)
        /// The last automatic or manual try found no position.
        case failed
    }

    /// True when the visit has no arrival yet: the app tries GPS by itself as soon as the visit opens.
    public static func shouldRecordAutomatically(_ d: VisitDraft) -> Bool {
        d.state == .inProgress && d.arrivalGPS == nil && d.arrivalGPSNullReason == nil
    }

    /// Ask for one fix and record it. A failed try writes nothing (never a guessed position): the screen offers
    /// "Try again" and "Save without GPS". Returns true when a position was recorded.
    @discardableResult
    public static func record(_ writer: VisitWriter, location: LocationProviding, now: () -> Date = Date.init) async -> Bool {
        guard writer.draft.state == .inProgress, let fix = await location.currentFix() else { return false }
        return (try? Arrive.record(writer, fix: fix, now: now())) != nil
    }

    public static func status(_ d: VisitDraft, locating: Bool, lastTryFailed: Bool) -> Status {
        if locating { return .locating }
        if let g = d.arrivalGPS { return .recorded(accuracyM: Int(g.accuracyM.rounded())) }
        if lastTryFailed { return .failed }
        if let r = d.arrivalGPSNullReason { return .noGPS(r) }
        return .waiting
    }

    public static func text(_ s: Status) -> String {
        switch s {
        case .waiting: return "GPS, date and time are recorded by themselves when the visit opens."
        case .locating: return "Getting your GPS position…"
        case .recorded(let m): return "GPS, date and time recorded (accuracy about \(m) m)."
        case .noGPS(let r): return "Saved without GPS: \(r)"
        case .failed: return "Couldn't get a GPS position. Step outside and tap Try again, or save without GPS."
        }
    }

    /// The retry button's title (the first try is automatic).
    public static func retryTitle(_ s: Status) -> String {
        switch s {
        case .recorded: return "Record GPS again"
        case .locating: return "Getting GPS…"
        default: return "Try again"
        }
    }

    /// "Save without GPS" is offered only after a failed try.
    public static func offersNoGPS(_ s: Status) -> Bool { s == .failed }
}

// MARK: S13 what each step lists

public struct StepTodo: Equatable, Sendable, Identifiable {
    public var text: String
    /// The checklist item behind it, when there is one (so it can be closed with a reason).
    public var itemID: String?
    public var id: String { (itemID ?? "") + "|" + text }
}

public enum StepItems {
    /// Standard items that a step's own forms, photo rows or rules complete. The step's checklist list leaves them
    /// out (they would show twice); they can still be closed with a reason from "Still to do".
    public static let coveredByForms: Set<String> = [
        "ARR-1", "ARR-2", "ARR-3", "BLD-1", "BLD-2", "BLD-3", "WT-1", "RM-1", "RM-2", "RM-3", "FL-1",
        "FR-1", "FR-2", "FR-3", "FR-4", "FN-1", "FN-2", "FN-3", "LT-1", "LT-2", "RF-1", "RF-2", "RF-3",
        "ST-1", "ST-2", "ST-3", "ST-4", "UT-1", "UT-2", "UT-3",
    ]

    /// The items for the step's "Checklist for this step" list: only those no form on the step covers (photos of
    /// damage, job-type extras, extra checklist items). Office questions have their own step.
    public static func uncovered(_ step: VisitStep, in d: VisitDraft) -> [ChecklistEntry] {
        guard step != .review, step != .questions else { return [] }
        return d.checklist.filter {
            VisitStep.step(for: $0) == step && $0.source != .planGen
                && !($0.source == .standard && coveredByForms.contains($0.id))
        }
    }

    /// The step's "Still to do" lines in plain words, each with its checklist item when there is one.
    public static func todo(_ step: VisitStep, in d: VisitDraft, review: ReviewOutcome? = nil) -> [StepTodo] {
        let p = VisitSteps.progress(of: step, in: d, review: review)
        let missingItems = d.checklist.filter {
            VisitStep.step(for: $0) == step && $0.required && ItemState.of($0, in: d) == .missing
        }
        // Items listed in full below ("Checklist for this step") are not repeated here.
        let listedBelow = Set(uncovered(step, in: d).map(\.id))
        return p.missing.compactMap { text in
            let item = missingItems.first { $0.title == text || (text == Arrive.gpsText && $0.id == Arrive.gpsItem) }
            if let item, listedBelow.contains(item.id) { return nil }
            return StepTodo(text: DisplayNames.clean(text, in: d), itemID: item?.id)
        }
    }
}

// MARK: S10 review: what's missing first, each line opens its step

extension VisitStep {
    /// The step where a record of this kind is edited.
    public static func step(forElement id: String, in d: VisitDraft) -> VisitStep? {
        let fp = d.floorplan, s = d.structure, site = d.site
        if fp.buildings.contains(where: { $0.id == id }) || fp.floors.contains(where: { $0.id == id }) { return .building }
        if fp.wallTypes.contains(where: { $0.id == id }) { return .wallTypes }
        if fp.walls.contains(where: { $0.id == id }) || fp.openings.contains(where: { $0.id == id })
            || fp.rooms.contains(where: { $0.id == id }) { return .rooms }
        let structure: [String] = s.members.map(\.id) + s.foundations.map(\.id) + s.sheathing.map(\.id)
            + s.hardware.map(\.id) + s.chimneys.map(\.id) + s.roofing.map(\.id) + s.postSupports.map(\.id)
        if structure.contains(id) { return .structure }
        if site.utilities.contains(where: { $0.id == id }) { return .utilities }
        let siteIDs: [String] = site.groundSlopes.map(\.id) + site.propertyLines.map(\.id) + site.nearbyStructures.map(\.id)
        if siteIDs.contains(id) { return .site }
        if d.measurements.measurements.contains(where: { $0.id == id }) { return .measurements }
        return nil
    }
}

extension ReviewModel {
    /// One "still to do" line on the review: plain words, and the step it opens.
    public struct Todo: Equatable, Sendable, Identifiable {
        public var message: String
        public var step: VisitStep?
        /// The checklist item, when the line can be closed with a reason.
        public var itemID: String?
        public var id: String { message }
    }

    /// Everything that stops the visit from being finished, in plain words, each pointing at its step.
    public func todo(in d: VisitDraft) -> [Todo] {
        var seen = Set<String>()
        return outcome.blocking.compactMap { raw in
            let t = outcome.targets[raw]
            let itemID = t?.itemID
            var step = t?.step
            // A building's missing tape checks are done on the Tape checks step, not in Building setup.
            if itemID == nil, raw.contains("overall dimensions") { step = .measurements }
            if step == nil, let i = itemID, let item = d.checklist.first(where: { $0.id == i }) { step = VisitStep.step(for: item) }
            if step == nil, let e = t?.elementID { step = VisitStep.step(forElement: e, in: d) }
            if step == nil { step = Self.guessStep(raw) }
            let message = DisplayNames.clean(raw, in: d)
            guard seen.insert(message).inserted else { return nil }
            return Todo(message: message, step: step, itemID: itemID)
        }
    }

    /// Steps named in a message ("… on the Rooms screen", "(Building setup)").
    static func guessStep(_ message: String) -> VisitStep? {
        if message.contains("Rooms screen") { return .rooms }
        if message.contains("Building setup") { return .building }
        return nil
    }

    /// Items that are not required and still open ("worth doing if you can"). Items the visit mode made optional
    /// are not in here: they are counted once, in `notNeededLine`.
    public var optionalOpen: [Row] {
        sections.flatMap(\.rows).filter { !$0.item.required && $0.item.modeScope == nil && $0.state == .missing }
    }

    /// Items done or closed with a reason (shown folded away on the review).
    public var finished: [Row] { sections.flatMap(\.rows).filter { $0.state != .missing } }
}
