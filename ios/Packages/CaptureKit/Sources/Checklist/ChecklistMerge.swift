import Foundation
import CaptureModels

// Merge rules (docs/CHECKLIST.md §3). Mirrored in server/src/checklist/merge.ts; a shared fixture
// (shared/checklists/fixtures/merge-cases.json) checks both give the same item IDs in the same order.
//
// 1. The standard list for the job type (with its extras), unchanged and in order.
// 2. Plan gen site questions (only who_can_answer "site visit"), each its own REQUIRED item "PG-<key>". Never dropped.
// 3. Fable items. An item whose ID is already in the list (a standard or plan gen item it repeats) is not added
//    again: the existing item gets `alsoAskedBy: [.fable]`. Nothing already in the list is ever removed or
//    changed otherwise.

public enum ChecklistMerge {
    public static let planGenSection = "Plan gen questions"
    /// Used when a Fable item comes without a section.
    public static let fableSection = "Fable"
    public static let planGenPrefix = "PG-"

    /// The checklist item for one plan gen site question. `assumed_now` is never shown here.
    public static func questionEntry(_ q: SiteQuestion, id: String? = nil) -> ChecklistEntry {
        var why: String?
        if let name = q.stepName { why = q.step.map { "Plan gen question, step \($0): \(name)" } ?? "Plan gen question: \(name)" }
        return ChecklistEntry(id: id ?? planGenPrefix + q.key, source: .planGen, section: planGenSection,
                              title: q.question, how: .form, values: q.answerFields, why: why, required: true,
                              questionKey: q.key)
    }

    /// Items for every site-visit question, in file order. A repeated key gets "-2", "-3"... so nothing is dropped.
    public static func questionEntries(_ set: SiteQuestionSet?) -> [ChecklistEntry] {
        guard let set else { return [] }
        var used = Set<String>()
        return set.siteVisitQuestions.map { q in
            var id = planGenPrefix + q.key, n = 1
            while used.contains(id) { n += 1; id = "\(planGenPrefix)\(q.key)-\(n)" }
            used.insert(id)
            return questionEntry(q, id: id)
        }
    }

    /// Site-visit questions whose answer type the app doesn't know: answered as plain text. The caller logs each as
    /// `checklist.question_unknown_type` (key and type only).
    public static func unknownTypeQuestions(_ set: SiteQuestionSet?) -> [SiteQuestion] {
        (set?.siteVisitQuestions ?? []).filter { $0.form.unknownType != nil }
    }

    public static func merge(standard: [ChecklistEntry], questions: SiteQuestionSet?,
                             fable: [ChecklistResponse.Item]) -> [ChecklistEntry] {
        var out = standard
        var index: [String: Int] = [:]
        for (i, e) in out.enumerated() where index[e.id] == nil { index[e.id] = i }
        for q in questionEntries(questions) {
            // A question whose ID collides with a standard ID still gets its own item (never dropped).
            var e = q
            while index[e.id] != nil { e.id += "-q" }
            index[e.id] = out.count
            out.append(e)
        }
        for f in fable {
            if let i = index[f.id] {
                // A repeat of a standard or plan gen item is marked; Fable repeating its own item is just dropped.
                if out[i].source != .fable && !out[i].alsoAskedBy.contains(.fable) { out[i].alsoAskedBy.append(.fable) }
                continue
            }
            index[f.id] = out.count
            out.append(ChecklistEntry(id: f.id, source: .fable, section: f.section.isEmpty ? fableSection : f.section,
                                      title: f.title, where: f.where, how: f.how, values: f.values ?? [], why: f.why,
                                      required: f.required))
        }
        return out
    }

    /// The Fable part of a server checklist, ready for `merge`: Fable's own items, plus one stand-in per item the
    /// server marked `also_asked_by: fable` (so the same item gets the same mark here).
    public static func fableItems(from response: ChecklistResponse) -> [ChecklistResponse.Item] {
        response.items.compactMap { item in
            if item.source == .fable { return item }
            guard item.alsoAskedBy?.contains(.fable) == true else { return nil }
            var copy = item
            copy.source = .fable
            copy.alsoAskedBy = nil
            return copy
        }
    }
}
