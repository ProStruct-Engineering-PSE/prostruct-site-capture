import CaptureModels
import Foundation

// Drawing pins in the package (round 3, Part C): the rules for drawing_pins.json, the same ones as in
// tools/validator/validate_package.py (`check_drawing_pins`), run on the iPad before sealing and before assembly.

/// D-R3-2 (decided by Talha): which checklist items a pin may be about. Only what a drawing can show: items asked for
/// with a form or a measurement. Never location and time (`auto`), a photo item, a room scan or a note item, and
/// never an office question. The validator has the same set (`PINNABLE_HOW` in tools/validator/validate_package.py);
/// `Review3ParityTests` checks the two agree.
public enum PinRules {
    public static let pinnableHow: Set<ChecklistFile.How> = [.form, .measurement]

    public static func canPin(_ item: ChecklistEntry) -> Bool {
        item.source != .planGen && pinnableHow.contains(item.how)
    }

    /// Said on screen and in the package check when a pin is about any other item.
    public static let refusal = "A pin can only check what a drawing can show (sizes, types and distances). "
        + "Take photos and scans on their own step."
}

extension PackageChecker {
    /// Problems in the visit's pins and in the checklist items they close. Empty = fine (also with no pins at all).
    public static func drawingPins(_ d: VisitDraft) -> [String] {
        var p: [String] = []
        let state = d.drawingPins ?? DrawingPinsDraft()
        let pins = state.pins
        let drawings = Dictionary(state.drawings.map { ($0.fileID, $0) }, uniquingKeysWith: { a, _ in a })
        let items = Set(d.checklist.map(\.id))
        let officeItems = Set(d.checklist.filter { $0.source == .planGen }.map(\.id))
        let photoIDs = Set(d.photos.map(\.id))
        let records = d.recordTrees()
        func ok(_ s: String?) -> Bool { NullReason.isValid(s) }

        if Set(state.drawings.map(\.fileID)).count != state.drawings.count { p.append("drawing pins: a drawing is listed twice") }
        for dr in state.drawings where pins.contains(where: { $0.drawingFileID == dr.fileID }) {
            let wh = "drawing \(dr.fileID)"
            for f in dr.nullFields where !ok(dr.nullReasons[f]) { p.append("\(wh): '\(f)' is null without a reason") }
            for f in dr.nullReasons.keys.sorted() where !dr.nullFields.contains(f) {
                p.append("\(wh): reason given for '\(f)', which has a value or is not a field")
            }
            if let n = dr.pages, n < 1 { p.append("\(wh): pages must be 1 or more") }
        }

        var seenIDs = Set<String>(), seenNumbers = Set<Int>()
        for pin in pins {
            let wh = "pin \(pin.id)"
            if !seenIDs.insert(pin.id).inserted { p.append("\(wh): pin ID is used twice") }
            if !seenNumbers.insert(pin.number).inserted { p.append("\(wh): pin number \(pin.number) is used twice") }
            if pin.id != DrawingPin.id(number: pin.number) { p.append("\(wh): ID does not match number \(pin.number)") }
            if !(0...1).contains(pin.xFrac) || !(0...1).contains(pin.yFrac) {
                p.append("\(wh): the place is outside the page (x_frac and y_frac must be 0 to 1)")
            }
            if pin.page < 1 { p.append("\(wh): page must be 1 or more") }
            if let dr = drawings[pin.drawingFileID] {
                if let n = dr.pages, pin.page > n { p.append("\(wh): page \(pin.page) is past the drawing's \(n) page(s)") }
            } else {
                p.append("\(wh): drawing '\(pin.drawingFileID)' is not in the drawings list")
            }
            for ph in pin.photos where !photoIDs.contains(ph) { p.append("\(wh): photo '\(ph)' is not in this visit") }
            if pin.photos.isEmpty && !ok(pin.photoNullReason) { p.append("\(wh): add a photo, or say why there is none") }
            if !pin.photos.isEmpty && pin.photoNullReason != nil { p.append("\(wh): has a photo and a reason for no photo") }
            let hasValues = !(pin.values ?? [:]).isEmpty

            guard let item = pin.itemID else {
                // A free note pin: a note, nothing else.
                if pin.status != nil { p.append("\(wh): a pin with no checklist item has no status") }
                if !ok(pin.note) { p.append("\(wh): a pin with no checklist item needs a note") }
                if pin.values != nil || !pin.elementIDs.isEmpty || pin.reason != nil {
                    p.append("\(wh): a pin with no checklist item has no values, records or reason")
                }
                continue
            }
            if !items.contains(item) { p.append("\(wh): checklist item '\(item)' is not in this visit") }
            else if officeItems.contains(item) { p.append("\(wh): checklist item '\(item)' is an office question: those are never pinned") }
            else if let e = d.checklist.first(where: { $0.id == item }), !PinRules.pinnableHow.contains(e.how) {
                p.append("\(wh): checklist item '\(item)' is one a drawing can't show (only form and measurement items are pinned)")
            }
            guard let status = pin.status else { p.append("\(wh): needs a status"); continue }
            if status != .cantVerify && pin.reason != nil { p.append("\(wh): only a can't-verify pin has a reason") }
            switch status {
            case .confirmed:
                if pin.values != nil || !pin.elementIDs.isEmpty {
                    p.append("\(wh): a confirmed pin has no values (the drawing holds them)")
                }
            case .cantVerify:
                if !ok(pin.reason) { p.append("\(wh): can't verify needs a reason") }
                if pin.values != nil || !pin.elementIDs.isEmpty { p.append("\(wh): a can't-verify pin has no values") }
            case .different:
                if pin.elementIDs.isEmpty {
                    if hasValues { p.append("\(wh): values without the record they are in (element_ids)") }
                    else if !ok(pin.note) { p.append("\(wh): different needs the corrected values, or a note that says what differs") }
                } else if !hasValues {
                    p.append("\(wh): different names a record but copies no values from it")
                }
                for eid in pin.elementIDs {
                    let found = records.filter { $0.id == eid }
                    if found.isEmpty { p.append("\(wh): element '\(eid)' does not exist in this package"); continue }
                    for (f, v) in (pin.values ?? [:]).sorted(by: { $0.key < $1.key }) {
                        // Same rule as site answers: a field the record has must be equal. Floors share IDs
                        // between buildings, so one of the records with this ID must agree.
                        if !found.contains(where: { $0.fields[f] == nil || $0.fields[f] == v }) {
                            p.append("\(wh): '\(f)' differs from element \(eid): the two must match")
                        }
                    }
                }
            }
        }

        // Checklist items closed by pins, and pin IDs in captures.
        let byID = Dictionary(pins.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for (itemID, prog) in d.progress.sorted(by: { $0.key < $1.key }) {
            let wh = "checklist \(itemID)"
            for c in prog.captures where DrawingPin.isPinID(c) && byID[c] == nil {
                p.append("\(wh): pin '\(c)' is not in this visit")
            }
            guard let closing = prog.closedByPins else { continue }
            if prog.status != .closedWithReason { p.append("\(wh): closed_by_pins on an item that is not closed with a reason") }
            if closing.isEmpty { p.append("\(wh): closed_by_pins is empty") }
            if let e = d.checklist.first(where: { $0.id == itemID }), !PinRules.pinnableHow.contains(e.how) {
                p.append("\(wh): closed_by_pins on an item a drawing can't show (only form and measurement items)")
            }
            for c in closing {
                guard let pin = byID[c] else { p.append("\(wh): closed by pin '\(c)', which is not in this visit"); continue }
                if pin.itemID != itemID { p.append("\(wh): closed by pin '\(c)', which is about another item") }
            }
        }
        return p
    }
}
