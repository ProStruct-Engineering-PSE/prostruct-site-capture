import CaptureModels
import Foundation

// C-07 Review gate: every checklist item is done, closed with a reason, or missing. The visit can't be sealed while a
// required item is missing (unless the engineer gives a reason). Sealing makes the visit read-only; a correction is
// a new visit.

/// What the review gate says. The app wires `ReviewGating` to Agent E's `ReviewGate.evaluate(_:)`
/// (`canSeal`, `blocking`, `warnings`), mapping each issue to its message.
public struct ReviewOutcome: Equatable, Sendable {
    public var canSeal: Bool
    public var blocking: [String]
    public var warnings: [String]
    /// UX-S10: where a blocking message points (its checklist item, element or step), keyed by the message, so the
    /// review can open the right step. Messages with no target stay on the review.
    public var targets: [String: ReviewTarget]
    public init(canSeal: Bool, blocking: [String], warnings: [String], targets: [String: ReviewTarget] = [:]) {
        self.canSeal = canSeal; self.blocking = blocking; self.warnings = warnings; self.targets = targets
    }
}

/// What a review message is about.
public struct ReviewTarget: Equatable, Sendable {
    public var itemID: String?
    public var elementID: String?
    public var step: VisitStep?
    public init(itemID: String? = nil, elementID: String? = nil, step: VisitStep? = nil) {
        self.itemID = itemID; self.elementID = elementID; self.step = step
    }
}

public protocol ReviewGating {
    func evaluate(_ draft: VisitDraft) -> ReviewOutcome
}

/// The basic rules, used when Agent E's gate is not wired in: required items closed, questions closed by valid
/// answers, records pass the evidence rules. Plus warnings that never block.
public struct BasicReviewGate: ReviewGating {
    public init() {}
    public func evaluate(_ d: VisitDraft) -> ReviewOutcome {
        var blocking: [String] = []
        var warnings: [String] = []
        var targets: [String: ReviewTarget] = [:]
        for i in d.checklist where i.required && ItemState.of(i, in: d) == .missing {
            blocking.append("Missing: \(i.title)")
            targets[blocking.last!] = ReviewTarget(itemID: i.id)
        }
        for q in d.questions?.siteVisitQuestions ?? [] {
            if let a = d.answers.first(where: { $0.key == q.key }) {
                for p in a.problems(for: q) {
                    blocking.append("\(q.question): \(p)")
                    targets[blocking.last!] = ReviewTarget(itemID: d.checklist.first { $0.questionKey == q.key }?.id,
                                                           step: .questions)
                }
            }
        }
        for (id, m) in Self.recordProblemsByElement(d) {
            blocking.append(m)
            targets[m] = ReviewTarget(elementID: id)
        }
        if d.project.projectNumber == nil {
            warnings.append("This visit has no project. Link it now; it can't be uploaded until it is linked.")
        }
        if d.fable.status != .ok { warnings.append(ErrorCode.fableFailed.userMessage) }
        return ReviewOutcome(canSeal: blocking.isEmpty, blocking: blocking, warnings: warnings, targets: targets)
    }

    static func recordProblems(_ d: VisitDraft) -> [String] { recordProblemsByElement(d).map(\.1) }

    static func recordProblemsByElement(_ d: VisitDraft) -> [(String, String)] {
        var out: [(String, String)] = []
        func check<V>(_ list: [Record<V>]) { for r in list { out += r.evidenceProblems().map { (r.id, $0) } } }
        check(d.floorplan.buildings); check(d.floorplan.floors); check(d.floorplan.wallTypes); check(d.floorplan.walls)
        check(d.floorplan.openings); check(d.floorplan.rooms); check(d.structure.members)
        check(d.structure.foundations); check(d.structure.sheathing); check(d.structure.hardware)
        check(d.structure.chimneys); check(d.structure.roofing); check(d.structure.postSupports)
        check(d.site.groundSlopes)
        check(d.site.propertyLines); check(d.site.nearbyStructures); check(d.site.utilities)
        check(d.measurements.measurements)
        return out
    }
}

/// The review screen's rows.
public struct ReviewModel: Equatable, Sendable {
    public struct Row: Equatable, Sendable, Identifiable {
        public var item: ChecklistEntry
        public var state: ItemState
        public var captureCount: Int
        public var id: String { item.id }
        public init(item: ChecklistEntry, state: ItemState, captureCount: Int) {
            self.item = item; self.state = state; self.captureCount = captureCount
        }
        /// Ready-made reasons for this item.
        public var reasonPresets: [String] {
            var r = ["No access", "Covered by finishes, can't see", "Owner did not allow"]
            if item.requiredIfPresent { r.insert("Not present", at: 0) }
            return r
        }
    }
    public struct Section: Equatable, Sendable, Identifiable {
        public var title: String
        public var rows: [Row]
        public var id: String { title }
    }

    public let sections: [Section]
    public let outcome: ReviewOutcome
    public let isSealed: Bool

    public init(draft d: VisitDraft, gate: ReviewGating) {
        var order: [String] = []
        var bySection: [String: [Row]] = [:]
        for i in d.checklist {
            if bySection[i.section] == nil { order.append(i.section) }
            bySection[i.section, default: []].append(Row(item: i, state: ItemState.of(i, in: d),
                                                         captureCount: d.progress[i.id]?.captures.count ?? 0))
        }
        sections = order.map { Section(title: $0, rows: bySection[$0] ?? []) }
        outcome = gate.evaluate(d).addingFloorPlanChecks(d) // A4: origin check (FloorPlanChecks.swift)
        isSealed = d.state == .sealed
    }

    public var missingRequired: [Row] { sections.flatMap(\.rows).filter { $0.item.required && $0.state == .missing } }
    public var counts: (done: Int, closed: Int, missing: Int) {
        let all = sections.flatMap(\.rows)
        return (all.filter { $0.state == .done }.count,
                all.filter { if case .closedWithReason = $0.state { return true } else { return false } }.count,
                all.filter { $0.state == .missing }.count)
    }

    /// Close an item with a reason ("no attic access").
    public static func close(_ itemID: String, reason: String, writer: VisitWriter) throws {
        guard ReasonText.isValid(reason) else {
            throw FormErrors([FormProblem(field: "reason", message: "Say why (at least 3 letters).")])
        }
        var p = writer.draft.progress[itemID] ?? ItemProgress()
        // The engineer's own reason: from now on drawing pins leave this item alone.
        p.status = .closedWithReason; p.reason = ReasonText.clean(reason); p.closedByPins = nil
        try writer.apply(.setItemProgress(itemID: itemID, progress: p))
    }

    /// Mark an item done by hand (the engineer checked it), keeping its captures.
    /// Refused for items a rule decides (e.g. BLD-3 needs 2 real tape checks) and for items with no recorded value:
    /// the engineer enters the value, or closes the item with a reason.
    public static func markDone(_ itemID: String, writer: VisitWriter) throws {
        if let why = ItemEvidence.handDoneRefusal(itemID, in: writer.draft) {
            throw FormErrors([FormProblem(field: "status", message: why)])
        }
        var p = writer.draft.progress[itemID] ?? ItemProgress()
        p.status = .done; p.reason = nil; p.closedByPins = nil
        try writer.apply(.setItemProgress(itemID: itemID, progress: p))
    }

    /// Back to missing (keeps captures). An item closed by drawing pins reopens when its pins are deleted or
    /// changed on the drawing, not here (the pin would close it again at once).
    public static func reopen(_ itemID: String, writer: VisitWriter) throws {
        if let label = PinClosing.cardLabel([itemID], in: writer.draft) {
            throw FormErrors([FormProblem(field: "status", message: "\(label.text). Open the drawing and change or "
                                          + "delete the pin to reopen this.")])
        }
        var p = writer.draft.progress[itemID] ?? ItemProgress()
        p.status = .notDone; p.reason = nil
        try writer.apply(.setItemProgress(itemID: itemID, progress: p))
    }

    public struct Blocked: Error, Equatable, Sendable {
        public var blocking: [String]
        public var message: String { ErrorCode.reviewRequiredMissing.userMessage }
    }

    /// Seal: only when the gate allows it. After this the visit is read-only.
    public static func seal(_ writer: VisitWriter, gate: ReviewGating, now: Date, log: FlowLog = NoFlowLog()) throws {
        try AutoProgress.apply(writer)
        let o = gate.evaluate(writer.draft).addingFloorPlanChecks(writer.draft) // A4: origin check
        var ctx = ["visit_id": writer.draft.visitID]
        if let pn = writer.draft.project.projectNumber { ctx["project_number"] = pn }
        guard o.canSeal else {
            log.log(.visitReviewBlocked, ctx.merging(["code": ErrorCode.reviewRequiredMissing.rawValue,
                                                      "blocking": "\(o.blocking.count)"]) { a, _ in a })
            throw Blocked(blocking: o.blocking)
        }
        // Visit modes: floors the mode did not ask about are written as "not needed" (see VisitModes.swift).
        for c in VisitModes.placeholderFloors(writer.draft, now: now) { try writer.apply(c) }
        try writer.apply(.seal(endedAt: Timestamps.string(now)))
        log.log(.visitSealed, ctx)
    }
}

#if DEBUG
// A8: device-test fast path, so Talha can reach seal and upload without closing ~30 items by hand. DEBUG builds
// only: this code does not exist in a Release build (and Release builds also refuse to build with stand-ins active).
extension ReviewModel {
    public static let debugCloseAllReason = "TEST BUILD: closed in bulk for a seal and upload test"

    /// Close every item that is still missing (required or not) with `debugCloseAllReason`. Items already done or
    /// closed are left alone. Returns how many were closed. Other blockers (origin check, record problems) remain.
    @discardableResult
    public static func debugCloseAllRemaining(writer: VisitWriter) throws -> Int {
        var n = 0
        for item in writer.draft.checklist where ItemState.of(item, in: writer.draft) == .missing {
            try close(item.id, reason: debugCloseAllReason, writer: writer)
            n += 1
        }
        return n
    }
}
#endif
