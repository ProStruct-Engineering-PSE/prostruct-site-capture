import Checklist
import CaptureModels
import Foundation

// A6: when is a checklist item really done?
//
// The first iPhone test found BLD-3 ("two or more overall tape dimensions per building") marked done by ONE tape check
// whose length was null with a reason: the form save marked every item it was given, whatever the record held. The
// rules now:
//
// 1. **Rule items** (`ruled`): only a rule in `AutoProgress` decides them, from the visit's data. A form save links
//    the record but never sets the status. If the data stops meeting the rule (a value removed, a record deleted),
//    the item goes back to "not done". They can't be marked done by hand; they can be closed with a reason.
// 2. **Value items** (other standard items that ask for package values, e.g. FN-3 anchor bolts): done only while at
//    least one linked record has a real (non-null) value in one of the fields the item asks for (`ChecklistEntry
//    .values`). A photo item (`how == .photo`) is done by a linked photo. A record whose fields are all "can't check"
//    does not count: the engineer closes the item with a reason instead, so the package says why.
// 3. A reason is never undone by a rule. Items from Fable or plan gen are left to the engineer (plan gen items follow
//    their answers).
public enum ItemEvidence {
    /// Items decided only by `AutoProgress` rules.
    public static let ruled: Set<String> = [
        "ARR-1", "ARR-2", "ARR-3", "BLD-1", "BLD-2", "BLD-3", "WT-1", "RM-1", "RM-2", "FL-1",
        "ST-1", "ST-2", "ST-3", "ST-4", "UT-1", "UT-2", "UT-3", "WA-1", "DM-1", "RF-2", "FR-4",
        "BLD-4", "FL-2", "GC-7",
    ]

    /// Standard items a form save links records to (the screens pass these as `itemIDs`). Only these are "value
    /// items". Most job-type extras (REM-, ADU-, GC-, ADD-) are not linked by any form: the engineer marks them done by
    /// hand (photo extras are also done by a tagged photo). GC-6 (foundation form) and REM-4 (its own form) are linked.
    public static let formLinked: Set<String> = [
        "RM-3", "FR-1", "FR-2", "FR-3", "FN-1", "FN-2", "FN-3", "LT-1", "LT-2", "RF-1", "RF-3", "GC-6", "REM-4",
    ]

    /// Fields a form pre-fills (plies 1, layers 1, a door's sill 0): a value there alone doesn't show real work.
    public static let prefilledFields: Set<String> = ["plies", "layers", "sill_height_ft"]

    public static func isRuled(_ itemID: String) -> Bool { ruled.contains(itemID) }

    /// Value fields per standard item ID, from the bundled standard list (for entries that arrive without `values`,
    /// such as the demo server's).
    static let bundledValues: [String: [String]] = {
        guard let f = try? StandardChecklists.bundledFile() else { return [:] }
        var out: [String: [String]] = [:]
        for i in f.items + f.extras.values.flatMap({ $0 }) { out[i.id] = i.values }
        return out
    }()

    /// The package fields an item asks for.
    public static func askedValues(_ item: ChecklistEntry) -> [String] {
        item.values.isEmpty ? (bundledValues[item.id] ?? []) : item.values
    }

    /// Standard (or job-type extra) items with values, not decided by a rule: done only from a record with a value.
    static func isValueItem(_ item: ChecklistEntry) -> Bool {
        item.source == .standard && formLinked.contains(item.id) && !askedValues(item).isEmpty
    }

    /// The record with this ID as flat JSON (values and evidence), or nil if no record has the ID.
    static func record(_ id: String, in d: VisitDraft) -> [String: JSONValue]? {
        func tree<V>(_ list: [Record<V>]) -> [String: JSONValue]? {
            guard let r = list.first(where: { $0.id == id }), case .object(let o)? = try? PackageJSON.tree(r) else {
                return nil
            }
            return o
        }
        let fp = d.floorplan, s = d.structure, site = d.site
        // One lookup per list (a single long `??` chain is too slow for the Swift type checker).
        let lookups: [() -> [String: JSONValue]?] = [
            { tree(fp.buildings) }, { tree(fp.floors) }, { tree(fp.wallTypes) }, { tree(fp.walls) },
            { tree(fp.openings) }, { tree(fp.rooms) }, { tree(s.members) }, { tree(s.foundations) },
            { tree(s.sheathing) }, { tree(s.hardware) }, { tree(s.chimneys) }, { tree(s.roofing) },
            { tree(site.groundSlopes) }, { tree(site.propertyLines) }, { tree(site.nearbyStructures) },
            { tree(site.utilities) }, { tree(d.measurements.measurements) }, { tree(s.postSupports) },
        ]
        for l in lookups { if let o = l() { return o } }
        return nil
    }

    /// True when a capture (photo, note, scan or record ID) shows real work on the item.
    public static func captureSupports(_ capture: String, item: ChecklistEntry, in d: VisitDraft) -> Bool {
        if d.photos.contains(where: { $0.id == capture }) { return item.how == .photo }
        if d.notes.contains(where: { $0.id == capture }) { return item.how == .note }
        if d.scannedRooms.contains(capture) && d.floorplan.rooms.contains(where: { $0.id == capture }) {
            return item.how == .scan
        }
        guard let o = record(capture, in: d) else { return false }
        let asked = askedValues(item).filter { o[$0] != nil }
        // A record of a kind the item doesn't describe (no asked field in it): it can't show the item done.
        guard !asked.isEmpty else { return false }
        return asked.contains { !prefilledFields.contains($0) && !(o[$0]?.isNull ?? true) }
    }

    /// For a value item: is it backed by at least one of its captures?
    public static func isSupported(_ item: ChecklistEntry, in d: VisitDraft) -> Bool {
        (d.progress[item.id]?.captures ?? []).contains { captureSupports($0, item: item, in: d) }
    }

    /// Of `itemIDs`, the ones still not done or closed (shown after a save: "Saved. Still open: FN-3").
    public static func openItems(_ itemIDs: [String], in d: VisitDraft) -> [String] {
        itemIDs.filter { id in
            guard let p = d.progress[id] else { return d.checklist.contains { $0.id == id } }
            return p.status == .notDone
        }
    }

    /// A short progress line for items counted by a rule, e.g. "Main house: 1 of 2 measured". nil when done.
    public static func progressNote(_ itemID: String, in d: VisitDraft) -> String? {
        switch itemID {
        case "BLD-3":
            let lines = tapeCheckShortfall(d)
            return lines.isEmpty ? nil : lines.joined(separator: "; ")
        default:
            return nil
        }
    }

    /// Per building with fewer than 2 real tape checks: "<name>: n of 2 measured".
    static func tapeCheckShortfall(_ d: VisitDraft) -> [String] {
        d.floorplan.buildings.compactMap { b in
            let n = realTapeChecks(d).filter { $0.values.buildingID == b.id }.count
            return n >= 2 ? nil : "\(b.values.name): \(n) of 2 measured"
        }
    }

    /// Tape checks with a length (a null length with a reason does not count).
    static func realTapeChecks(_ d: VisitDraft) -> [Record<MeasurementValues>] {
        d.measurements.measurements.filter { $0.values.kind == .tapeCheck && $0.values.lengthFt != nil }
    }

    /// Why an item can't be marked done by hand, or nil when it can.
    public static func handDoneRefusal(_ itemID: String, in d: VisitDraft) -> String? {
        guard let item = d.checklist.first(where: { $0.id == itemID }) else { return nil }
        if isRuled(itemID) {
            if let note = progressNote(itemID, in: d) { return "\(item.title): \(note). It completes by itself when measured." }
            return "\(item.title) completes by itself when the values are recorded. Or close it with a reason."
        }
        if isValueItem(item) && !isSupported(item, in: d) {
            return "\(item.title): nothing recorded with a value yet. Enter the value, or close it with a reason."
        }
        return nil
    }
}
