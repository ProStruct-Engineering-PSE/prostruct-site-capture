import CaptureModels
import FloorPlan
import Foundation

// UX-S1: deleting something added by mistake, while the visit is not finished. Always asked first on screen; this
// says whether it is allowed, what else names it, and makes the changes. A photo or voice note is removed from every
// record, answer and checklist item that names it (VisitChange.removePhoto / removeNote). The file stays in the visit
// folder but is no longer part of the visit.

public enum Removal {
    /// Why this element can't be deleted, in plain words, or nil when it can.
    public static func blocker(_ id: String, in d: VisitDraft) -> String? {
        if d.state == .sealed { return "This visit is finished and locked. Start a correction to change it." }
        let fp = d.floorplan
        if fp.walls.contains(where: { $0.id == id }) || fp.rooms.contains(where: { $0.id == id }) {
            return "Walls and rooms come from the room scan. Scan the room again to change them."
        }
        if fp.buildings.contains(where: { $0.id == id }) {
            if fp.buildings.count == 1 { return "Every visit needs a building. Edit this one instead." }
            let used = fp.walls.contains { $0.values.buildingID == id } || fp.floors.contains { $0.values.buildingID == id }
                || d.measurements.measurements.contains { $0.values.buildingID == id }
                || d.structure.roofing.contains { $0.values.buildingID == id }
                || d.site.groundSlopes.contains { $0.values.buildingID == id }
            if used { return "This building already has rooms, floors or measurements. Delete those first." }
        }
        if fp.wallTypes.contains(where: { $0.id == id }) {
            let n = fp.walls.filter { $0.values.wallTypeID == id }.count
            if n > 0 { return "\(n) wall\(n == 1 ? " uses" : "s use") this type. Give \(n == 1 ? "it" : "them") another type first." }
        }
        if fp.wallTypes.contains(where: { $0.values.measuredAtOpeningID == id }) {
            return "A wall type was measured at this opening. Change that wall type first."
        }
        if d.answers.contains(where: { $0.elementIDs.contains(id) }) {
            return "An office question's answer is about this. Change that answer first."
        }
        if let pin = d.pins.first(where: { $0.elementIDs.contains(id) }) {
            return "Pin \(pin.number) on a drawing says this is different from the drawing. Change or delete that pin first."
        }
        guard d.allElementIDs.contains(id) else { return "This is no longer in the visit." }
        return nil
    }

    /// The changes that delete an element: the element, and its ID in checklist captures and a building's tape checks.
    public static func changes(_ id: String, in d: VisitDraft) -> [VisitChange] {
        var out: [VisitChange] = [.removeElement(id: id)]
        for (item, p) in d.progress.sorted(by: { $0.key < $1.key }) where p.captures.contains(id) {
            var q = p
            q.captures.removeAll { $0 == id }
            // A value item with nothing left to show it done goes back to "not done" (AutoProgress skips items with
            // no captures, so it is done here).
            if q.status == .done, q.captures.isEmpty, let e = d.checklist.first(where: { $0.id == item }),
               ItemEvidence.isValueItem(e) {
                q.status = .notDone
            }
            out.append(.setItemProgress(itemID: item, progress: q))
        }
        for b in d.floorplan.buildings where b.values.tapeCheckIDs.contains(id) {
            var c = b
            c.values.tapeCheckIDs.removeAll { $0 == id }
            out.append(.upsertBuilding(c))
        }
        return out
    }

    /// Delete an element added by mistake. Checklist items it completed go back to "not done" by their rules.
    /// Logged as capture.element_removed with the ID only.
    public static func remove(_ id: String, writer: VisitWriter) throws {
        if let why = blocker(id, in: writer.draft) { throw FormErrors([FormProblem(field: "", message: why)]) }
        for c in changes(id, in: writer.draft) { try writer.apply(c) }
        try AutoProgress.apply(writer)
        CaptureEvents.record(.captureElementRemoved, ["visit_id": writer.draft.visitID, "element_id": id])
    }

    // MARK: photos and voice notes

    /// Where a photo or voice note is used, in plain words (shown before deleting it).
    public static func uses(ofMedia id: String, in d: VisitDraft) -> [String] {
        var out: [String] = []
        func add(_ s: String) { if !out.contains(s) { out.append(s) } }
        func scan<V>(_ list: [Record<V>]) {
            for r in list where r.evidence.photos.contains(id) || r.evidence.notes.contains(id) {
                add(DisplayNames.element(r.id, in: d))
            }
        }
        let fp = d.floorplan, s = d.structure, site = d.site
        scan(fp.buildings); scan(fp.floors); scan(fp.wallTypes); scan(fp.walls); scan(fp.openings); scan(fp.rooms)
        scan(s.members); scan(s.foundations); scan(s.sheathing); scan(s.hardware); scan(s.chimneys); scan(s.roofing)
        scan(s.postSupports)
        scan(site.groundSlopes); scan(site.propertyLines); scan(site.nearbyStructures); scan(site.utilities)
        scan(d.measurements.measurements)
        if site.yard.photos.contains(id) { add("Yard") }
        for a in d.answers where a.photos.contains(id) {
            add("Office question: " + (d.questions?.siteVisitQuestions.first { $0.key == a.key }?.question ?? "an answer"))
        }
        var items = Set(d.progress.filter { $0.value.captures.contains(id) }.map(\.key))
        if let p = d.photos.first(where: { $0.id == id }) { items.formUnion(p.checklistItemIDs) }
        if let n = d.notes.first(where: { $0.id == id }), let i = n.checklistItemID { items.insert(i) }
        for item in d.checklist where items.contains(item.id) { add("Checklist: \(item.title)") }
        for n in d.notes where n.photoID == id { add("\(DisplayNames.note(n.id, in: d)) is about this photo") }
        return out
    }

    /// "Delete Photo 4?" plus where it is used.
    public static func confirmMessage(ofMedia id: String, in d: VisitDraft) -> String {
        let uses = uses(ofMedia: id, in: d)
        let name = d.photos.contains { $0.id == id } ? DisplayNames.photo(id) : DisplayNames.note(id, in: d)
        if uses.isEmpty { return "\(name) isn't used anywhere yet. It will be removed from this visit." }
        return "\(name) is used in: \(uses.joined(separator: "; ")). It will be removed from all of them."
    }

    /// Delete a photo or voice note taken by mistake.
    public static func removeMedia(_ id: String, writer: VisitWriter) throws {
        if writer.draft.state == .sealed {
            throw FormErrors([FormProblem(field: "", message: "This visit is finished and locked. Start a correction to change it.")])
        }
        let kind: String
        if writer.draft.photos.contains(where: { $0.id == id }) {
            try writer.apply(.removePhoto(id: id)); kind = "photo"
        } else if writer.draft.notes.contains(where: { $0.id == id }) {
            try writer.apply(.removeNote(id: id)); kind = "note"
        } else {
            return
        }
        try AutoProgress.apply(writer)
        CaptureEvents.record(.captureMediaRemoved, ["visit_id": writer.draft.visitID, "media_id": id, "kind": kind])
    }
}
