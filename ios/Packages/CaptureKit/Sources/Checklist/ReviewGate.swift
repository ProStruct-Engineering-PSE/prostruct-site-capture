import Foundation
import CaptureModels

// The review screen's rules: the engineer can't seal (finish) the visit while anything below blocks.
// Warnings are shown but don't block.

public struct ReviewIssue: Codable, Equatable, Sendable {
    /// The checklist item this is about (e.g. "FR-1", "PG-stage1:Q1").
    public var itemID: String?
    /// The package element this is about (e.g. "J-1", "U-2").
    public var elementID: String?
    /// Plain English, shown to the engineer.
    public var message: String
    public var code: ErrorCode?
    public init(itemID: String? = nil, elementID: String? = nil, message: String, code: ErrorCode? = nil) {
        self.itemID = itemID; self.elementID = elementID; self.message = message; self.code = code
    }
}

public struct ReviewResult: Equatable, Sendable {
    public var canSeal: Bool
    public var blocking: [ReviewIssue]
    public var warnings: [ReviewIssue]
}

public enum ReviewGate {
    /// Tape check vs plan: allowed difference is the larger of 1 inch and 2% of the length (docs/SPEC.md).
    public static let scaleToleranceIn = 1.0
    public static let scaleTolerancePercent = 2.0
    public static let minTapeChecksPerBuilding = 2
    /// Shortest reason accepted for closing an item or a null.
    public static let minReasonLength = 3

    public static func evaluate(_ d: VisitDraft) -> ReviewResult {
        var blocking: [ReviewIssue] = [], warnings: [ReviewIssue] = []
        if d.state == .sealed {
            blocking.append(ReviewIssue(message: "This visit is already sealed. Start a correction to change it."))
        }

        // 1. Required items: done, or closed with a reason. Plan gen items are closed by their answer (rule 2).
        let questions = d.questions?.siteVisitQuestions ?? []
        let questionKeys = Set(questions.map(\.key))
        for e in d.checklist where e.required {
            if let k = e.questionKey, questionKeys.contains(k) { continue }
            let p = d.progress[e.id] ?? ItemProgress()
            switch p.status {
            case .done: continue
            case .closedWithReason where hasReason(p.reason): continue
            case .closedWithReason:
                blocking.append(ReviewIssue(itemID: e.id, message: "\(e.title): give a reason for closing it.",
                                            code: .reviewRequiredMissing))
            case .notDone:
                let hint = e.requiredIfPresent ? " If there isn't one, close it as \"not present\"." : " Capture it, or close it with a reason."
                blocking.append(ReviewIssue(itemID: e.id, message: "\(e.title) is missing.\(hint)",
                                            code: .reviewRequiredMissing))
            }
        }

        // 2. Every site-visit question: an answer that closes it. Re-check warning when it differs from plan gen's
        //    assumption.
        for q in questions {
            let itemID = d.checklist.first(where: { $0.questionKey == q.key })?.id ?? ChecklistMerge.planGenPrefix + q.key
            guard let a = d.answers.first(where: { $0.key == q.key }) else {
                blocking.append(ReviewIssue(itemID: itemID, message: "Plan gen question not answered: \(q.question) "
                                            + "Answer it, or give a reason why it can't be answered.",
                                            code: .reviewRequiredMissing))
                continue
            }
            for p in a.problems(for: q) {
                blocking.append(ReviewIssue(itemID: itemID, message: "\(q.question): \(p).", code: .reviewRequiredMissing))
            }
            if differsFromAssumption(a, q) == true, let assumed = q.assumedNow {
                warnings.append(ReviewIssue(itemID: itemID, message: "Your answer differs from what plan gen assumed "
                                            + "(\(assumed)). Please re-check it before you leave."))
            }
        }

        // 3. Every record: values have a method, nulls have reasons.
        var utilityWallMissing = Set<String>()
        for u in d.site.utilities where u.values.wallID == nil && !hasReason(u.evidence.nullReasons["wall_id"]) {
            utilityWallMissing.insert(u.id)
            let kind = u.values.kind.rawValue.replacingOccurrences(of: "_", with: " ")
            blocking.append(ReviewIssue(elementID: u.id, message: "Pick the wall the \(kind) is on, or say why you can't.",
                                        code: .reviewRequiredMissing))
        }
        for (id, problems) in recordProblems(d) {
            for p in problems {
                if utilityWallMissing.contains(id) && p.contains("'wall_id' is null without a reason") { continue }
                blocking.append(ReviewIssue(elementID: id, message: p, code: .packageInvalid))
            }
        }

        // 4. Walls to be removed must name where that comes from (scope text or plan sheet).
        for w in d.floorplan.walls where w.values.status == .toBeRemoved {
            let ref = w.values.removalSource?.ref.trimmingCharacters(in: .whitespaces) ?? ""
            if ref.isEmpty {
                blocking.append(ReviewIssue(elementID: w.id, message: "Wall \(w.id) is marked to be removed: name the "
                                            + "scope sentence or plan sheet that says so.", code: .packageInvalid))
            }
        }

        // 5. At least 2 tape checks per building (scale check).
        let tapeChecks = d.measurements.measurements.filter { $0.values.kind == .tapeCheck && $0.values.lengthFt != nil }
        for b in d.floorplan.buildings {
            let ids = Set(tapeChecks.filter { $0.values.buildingID == b.id || b.values.tapeCheckIDs.contains($0.id) }.map(\.id))
            if ids.count < minTapeChecksPerBuilding {
                blocking.append(ReviewIssue(elementID: b.id, message: "\(b.values.name): tape at least "
                                            + "\(minTapeChecksPerBuilding) overall dimensions (\(ids.count) so far).",
                                            code: .reviewRequiredMissing))
            }
        }

        // 6. Scale check warnings: tape vs plan over 1 in / 2%.
        for m in tapeChecks {
            guard let tape = m.values.lengthFt, let diff = scaleDifferenceIn(m.values) else { continue }
            let allowed = max(scaleToleranceIn, tape * 12 * scaleTolerancePercent / 100)
            if abs(diff) > allowed {
                warnings.append(ReviewIssue(elementID: m.id, message: "Tape check \(m.id) differs from the plan by "
                                            + "\(oneDecimal(abs(diff))) in (more than \(oneDecimal(allowed)) in). "
                                            + "Re-tape it or re-scan."))
            }
        }

        return ReviewResult(canSeal: blocking.isEmpty, blocking: blocking, warnings: warnings)
    }

    /// US dimensional lumber: nominal size -> actual size in inches (a "2x8" is 1.5 x 7.25).
    static let lumberActualByNominal: [Double: Double] = [2: 1.5, 3: 2.5, 4: 3.5, 6: 5.5, 8: 7.25, 10: 9.25, 12: 11.25,
                                                          14: 13.25]

    /// Does the answer differ from plan gen's `assumed_now`? nil when it can't tell.
    /// Choice answers: as `SiteAnswer.differsFromAssumption`. Number answers: it differs when a number in the
    /// assumption is not among the answer's numbers, counting actual lumber sizes as their nominal size. Extra answer
    /// numbers the assumption doesn't mention (e.g. a span) don't count as a difference.
    public static func differsFromAssumption(_ a: SiteAnswer, _ q: SiteQuestion) -> Bool? {
        guard let assumed = q.assumedNow?.lowercased(), let ans = a.answer else { return nil }
        if ans["value"]?.stringValue != nil { return a.differsFromAssumption(q) }
        let assumedNumbers = assumed.split(whereSeparator: { !"0123456789.".contains($0) }).compactMap { Double($0) }
        guard !assumedNumbers.isEmpty else { return nil }
        var answered = Set(ans.values.compactMap(\.numberValue))
        for (nominal, actual) in lumberActualByNominal where answered.contains(actual) { answered.insert(nominal) }
        return !assumedNumbers.allSatisfy(answered.contains)
    }

    static func oneDecimal(_ v: Double) -> String { String(format: "%.1f", v) }

    static func hasReason(_ r: String?) -> Bool {
        (r ?? "").trimmingCharacters(in: .whitespacesAndNewlines).count >= minReasonLength
    }

    /// Tape minus plan, in inches: `difference_in` if recorded, else from the two lengths.
    static func scaleDifferenceIn(_ m: MeasurementValues) -> Double? {
        if let d = m.differenceIn { return d }
        guard let t = m.lengthFt, let p = m.planLengthFt else { return nil }
        return (t - p) * 12
    }

    /// Evidence problems of every record in the draft, by element ID, in file order.
    static func recordProblems(_ d: VisitDraft) -> [(String, [String])] {
        var out: [(String, [String])] = []
        func add<V>(_ list: [Record<V>]) {
            for r in list { let p = r.evidenceProblems(); if !p.isEmpty { out.append((r.id, p)) } }
        }
        add(d.floorplan.buildings); add(d.floorplan.floors); add(d.floorplan.wallTypes); add(d.floorplan.walls)
        add(d.floorplan.openings); add(d.floorplan.rooms)
        add(d.structure.members); add(d.structure.foundations); add(d.structure.sheathing); add(d.structure.hardware)
        add(d.structure.chimneys); add(d.structure.roofing)
        add(d.site.groundSlopes); add(d.site.propertyLines); add(d.site.nearbyStructures); add(d.site.utilities)
        add(d.measurements.measurements)
        return out
    }
}
