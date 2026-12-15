// Merge rules (docs/CHECKLIST.md §3). Mirrors ios/Packages/CaptureKit/Sources/Checklist/ChecklistMerge.swift;
// shared/checklists/fixtures/merge-cases.json checks both give the same item IDs in the same order.
//
// 1. The standard list for the job type (with its extras), unchanged and in order.
// 2. Plan gen site questions (only who_can_answer "site visit"), each its own REQUIRED item "PG-<key>". Never dropped.
// 3. Fable items. An item whose ID is already in the list (a standard or plan gen item it repeats) is not added
//    again: the existing item gets also_asked_by ["fable"]. Nothing already in the list is ever removed or
//    changed otherwise.
import { siteVisitQuestions, type SiteQuestion, type SiteQuestionSet } from "./questions.js";
import type { ChecklistItem } from "./types.js";

export const PLAN_GEN_SECTION = "Plan gen questions";
export const FABLE_SECTION = "Fable";
export const PLAN_GEN_PREFIX = "PG-";

export function questionItem(q: SiteQuestion, id = PLAN_GEN_PREFIX + q.key): ChecklistItem {
  const why = q.step_name
    ? (typeof q.step === "number" ? `Plan gen question, step ${q.step}: ${q.step_name}` : `Plan gen question: ${q.step_name}`)
    : null;
  return { id, source: "plan_gen", section: PLAN_GEN_SECTION, title: q.question, where: null, how: "form",
           values: [...q.answer_fields], why, required: true, also_asked_by: [] };
}

/** Items for every site-visit question, in file order. A repeated key gets "-2", "-3"... so nothing is dropped. */
export function questionItems(set: SiteQuestionSet | null): ChecklistItem[] {
  const used = new Set<string>();
  return siteVisitQuestions(set).map((q) => {
    let id = PLAN_GEN_PREFIX + q.key;
    for (let n = 2; used.has(id); n++) id = `${PLAN_GEN_PREFIX}${q.key}-${n}`;
    used.add(id);
    return questionItem(q, id);
  });
}

export function mergeChecklist(standard: ChecklistItem[], questions: SiteQuestionSet | null,
                               fable: ChecklistItem[]): ChecklistItem[] {
  const out = standard.map((i) => ({ ...i, values: [...i.values], also_asked_by: [...i.also_asked_by] }));
  const index = new Map<string, number>();
  out.forEach((e, i) => { if (!index.has(e.id)) index.set(e.id, i); });
  for (const q of questionItems(questions)) {
    const e = { ...q };
    while (index.has(e.id)) e.id += "-q";
    index.set(e.id, out.length);
    out.push(e);
  }
  for (const f of fable) {
    const i = index.get(f.id);
    if (i !== undefined) {
      // A repeat of a standard or plan gen item is marked; Fable repeating its own item is just dropped.
      if (out[i].source !== "fable" && !out[i].also_asked_by.includes("fable")) out[i].also_asked_by.push("fable");
      continue;
    }
    index.set(f.id, out.length);
    out.push({ ...f, source: "fable", section: f.section || FABLE_SECTION, values: [...f.values], also_asked_by: [] });
  }
  return out;
}

/** Fable's output as checklist items: "FB-<n>" in output order, or the standard item's ID when Fable says it repeats
 *  one that exists (then the merge folds it into that item). */
export function fableOutputToItems(output: { items: Array<{ title: string; where: string; how: ChecklistItem["how"];
                                     values: string[]; why: string; required: boolean;
                                     duplicates_standard_id: string | null }> },
                                   standardIds: ReadonlySet<string>): ChecklistItem[] {
  return output.items.map((it, n) => ({
    id: it.duplicates_standard_id && standardIds.has(it.duplicates_standard_id) ? it.duplicates_standard_id : `FB-${n + 1}`,
    source: "fable", section: FABLE_SECTION, title: it.title, where: it.where.trim() ? it.where : null, how: it.how,
    values: [...it.values], why: it.why, required: it.required, also_asked_by: [],
  }));
}
