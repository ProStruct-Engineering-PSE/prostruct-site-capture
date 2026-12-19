import CaptureCore
import CaptureModels
import Foundation

// Drawing pins in the visit flow (round 3, Part C; docs/CHECKLIST.md §9, DECISIONS D-PIN-*). Models are in
// CaptureModels/DrawingPins.swift; the package rules in CaptureCore/PackagePins.swift. This file holds the logic the
// screens use, all of it plain Swift, tested on Linux:
//
// - `PinGeometry`: a tap -> fractions of the page, and back. A tap outside the page is refused, never moved onto it.
// - `PinForm`: what the pin sheet edits; builds and checks a pin.
// - `DrawingPins`: saving and deleting a pin (journaled), the drawing cards of the "Check drawings" step, the item
//   picker, which typed form a "different" pin uses, and what that form changed.
// - `PinClosing`: the ONE place that decides how pins close checklist items. `AutoProgress` calls it after every
//   change, so adding, editing or deleting a pin (or the record or photo behind one) keeps the item right.

// MARK: geometry

public enum PinGeometry {
    /// A place on a page as fractions of the page as shown: 0,0 = top-left corner, 1,1 = bottom-right corner.
    public struct Fraction: Equatable, Sendable {
        public var x: Double
        public var y: Double
        public init(x: Double, y: Double) { self.x = x; self.y = y }
    }

    /// A point in some coordinate space (which one is said by the function that returns it).
    public struct Point: Equatable, Sendable {
        public var x: Double
        public var y: Double
        public init(x: Double, y: Double) { self.x = x; self.y = y }
    }

    /// A tap in screen coordinates (origin top-left, y grows downward) against the rectangle the page is shown in,
    /// in the same coordinates. Nil when the tap is outside the page or the rectangle has no size: the tap is
    /// refused, never moved onto the page.
    public static func fraction(tapX: Double, tapY: Double, pageX: Double, pageY: Double, pageWidth: Double,
                                pageHeight: Double) -> Fraction? {
        guard pageWidth > 0, pageHeight > 0, [tapX, tapY, pageX, pageY, pageWidth, pageHeight].allSatisfy(\.isFinite)
        else { return nil }
        let f = Fraction(x: (tapX - pageX) / pageWidth, y: (tapY - pageY) / pageHeight)
        return (0...1).contains(f.x) && (0...1).contains(f.y) ? f : nil
    }

    /// Where a pin is drawn: the reverse of `fraction(tapX:...)`, in the same screen coordinates.
    public static func point(_ f: Fraction, pageX: Double, pageY: Double, pageWidth: Double, pageHeight: Double) -> Point {
        Point(x: pageX + f.x * pageWidth, y: pageY + f.y * pageHeight)
    }

    static func quarterTurns(_ rotation: Int) -> Int? {
        let r = ((rotation % 360) + 360) % 360
        return r % 90 == 0 ? r / 90 : nil
    }

    /// A point in PDF page space against the page's box. PDF page space has its origin at the BOTTOM-left and y
    /// grows upward; the box may start away from 0,0; `rotation` is the page's own rotation in degrees clockwise
    /// (0, 90, 180 or 270), which a viewer applies when it shows the page. The result is a fraction of the page AS
    /// SHOWN (after the rotation), from its top-left corner. Nil when the point is outside the box, the box has no
    /// size, or the rotation is not a quarter turn.
    public static func fraction(pdfX: Double, pdfY: Double, boxX: Double, boxY: Double, boxWidth: Double,
                                boxHeight: Double, rotation: Int) -> Fraction? {
        guard boxWidth > 0, boxHeight > 0, let turns = quarterTurns(rotation),
              [pdfX, pdfY, boxX, boxY, boxWidth, boxHeight].allSatisfy(\.isFinite) else { return nil }
        // Fractions along the unrotated page, from its bottom-left corner.
        let u = (pdfX - boxX) / boxWidth, v = (pdfY - boxY) / boxHeight
        guard (0...1).contains(u), (0...1).contains(v) else { return nil }
        switch turns {
        case 0: return Fraction(x: u, y: 1 - v)
        case 1: return Fraction(x: v, y: u)          // the left edge of the unrotated page is shown at the top
        case 2: return Fraction(x: 1 - u, y: v)
        default: return Fraction(x: 1 - v, y: 1 - u)  // the right edge of the unrotated page is shown at the top
        }
    }

    /// The reverse of `fraction(pdfX:...)`: the point in PDF page space (unrotated, origin bottom-left) for a
    /// fraction of the page as shown. Nil when the rotation is not a quarter turn.
    public static func pdfPoint(_ f: Fraction, boxX: Double, boxY: Double, boxWidth: Double, boxHeight: Double,
                                rotation: Int) -> Point? {
        guard let turns = quarterTurns(rotation) else { return nil }
        let u: Double, v: Double
        switch turns {
        case 0: u = f.x; v = 1 - f.y
        case 1: u = f.y; v = f.x
        case 2: u = 1 - f.x; v = f.y
        default: u = 1 - f.y; v = 1 - f.x
        }
        return Point(x: boxX + u * boxWidth, y: boxY + v * boxHeight)
    }

    /// Side of a pin marker in page units: about 1/40 of the page's shorter side, so it can be read on a letter
    /// page and on a large sheet alike.
    public static func markerSide(boxWidth: Double, boxHeight: Double) -> Double {
        max(14, min(boxWidth, boxHeight) / 40)
    }

    /// Side of a pin marker on screen, in points, at every zoom (round 3 review: page-sized markers were about 10 pt
    /// on an iPhone). At least 30 pt so the number can be read and the marker seen under a finger.
    public static let markerScreenSide = 34.0
    /// A tap this close to a pin's centre (points on screen) opens that pin: a 44 pt target.
    public static let tapRadius = 22.0

    /// Side of a marker in page units for the viewer's zoom (`scaleFactor`, screen points per page unit), so that it
    /// is `markerScreenSide` on screen.
    public static func markerSide(screenScale: Double) -> Double {
        screenScale > 0 ? markerScreenSide / screenScale : markerScreenSide
    }

    /// The pin a tap opens: the nearest one within `tapRadius` of the tap, all in screen points. Nil when none.
    public static func pin(atX x: Double, y: Double, among pins: [(id: String, x: Double, y: Double)]) -> String? {
        pins.map { ($0.id, hypot($0.x - x, $0.y - y)) }
            .filter { $0.1 <= tapRadius }
            .min { $0.1 < $1.1 }?.0
    }

    /// Fractions are stored to 5 decimal places (finer than anyone can tap).
    public static func rounded(_ v: Double) -> Double { (v * 100_000).rounded() / 100_000 }
}

// MARK: the pin sheet's form

/// What the pin sheet edits. The place comes from the tap and is never typed.
public struct PinForm: Equatable, Sendable {
    public var original: DrawingPin?
    public var drawing: PinnedDrawing
    public var page: Int
    public var xFrac: Double
    public var yFrac: Double
    /// Nil = a note only (not about a checklist item).
    public var itemID: String?
    public var status: PinStatus?
    public var reason = ""
    public var note = ""
    public var photos: [String] = []
    public var photoNullReason = ""
    /// For "different": the record that holds the corrected values, and a copy of the fields entered.
    public var elementIDs: [String] = []
    public var values: [String: JSONValue] = [:]

    /// A new pin at the place the engineer tapped.
    public init(drawing: PinnedDrawing, page: Int, at place: PinGeometry.Fraction) {
        self.drawing = drawing; self.page = page
        xFrac = PinGeometry.rounded(place.x); yFrac = PinGeometry.rounded(place.y)
    }

    public init(editing pin: DrawingPin, drawing: PinnedDrawing) {
        original = pin; self.drawing = drawing; page = pin.page; xFrac = pin.xFrac; yFrac = pin.yFrac
        itemID = pin.itemID; status = pin.status; reason = pin.reason ?? ""; note = pin.note ?? ""
        photos = pin.photos; photoNullReason = pin.photoNullReason ?? ""
        elementIDs = pin.elementIDs; values = pin.values ?? [:]
    }

    /// Reasons offered with one tap.
    public static let cantVerifyReasons = ["Covered by finishes, can't see", "No access", "Owner did not allow"]
    public static let noPhotoReasons = ["Nothing to see in a photo", "Too dark to photograph", "Owner did not allow photos"]

    /// Take the record a typed form just saved as this pin's corrected values.
    /// Editing the same record again adds to the fields entered before (they are still in the record).
    public mutating func setCorrection(_ c: PinCorrection) {
        values = elementIDs == [c.elementID] ? values.merging(c.values) { _, new in new } : c.values
        elementIDs = [c.elementID]
    }

    /// Anything chosen or typed since the sheet opened (item, status, reason, note, values, photos)? Cancel then asks
    /// before throwing it away.
    public func hasChanges(since start: PinForm) -> Bool { self != start }
    public static let discardTitle = "Discard this pin?"

    /// What stops this pin from being saved, by field. Empty = fine.
    public func problems(in d: VisitDraft) -> [FormProblem] {
        var p: [FormProblem] = []
        if !(0...1).contains(xFrac) || !(0...1).contains(yFrac) || page < 1 || (drawing.pages.map { page > $0 } ?? false) {
            p.append(FormProblem(field: "place", message: "The pin is not on the page. Delete it and tap the drawing again."))
        }
        if let item = itemID {
            if let e = d.checklist.first(where: { $0.id == item }) {
                if e.source == .planGen {
                    p.append(FormProblem(field: "item_id", message: "Office questions are answered on their own step."))
                } else if !PinRules.canPin(e) {
                    p.append(FormProblem(field: "item_id", message: PinRules.refusal))
                }
            } else {
                p.append(FormProblem(field: "item_id", message: "That checklist item is not in this visit."))
            }
            switch status {
            case nil: p.append(FormProblem(field: "status", message: "Pick As drawn, Different or Can't verify."))
            case .cantVerify?:
                if !ReasonText.isValid(reason) { p.append(FormProblem(field: "reason", message: "Say why it can't be verified.")) }
            case .different?:
                if elementIDs.isEmpty && !ReasonText.isValid(note) {
                    p.append(FormProblem(field: "values", message: "Enter what you found, or say in a note what is different."))
                }
            case .confirmed?: break
            }
        } else if !ReasonText.isValid(note) {
            p.append(FormProblem(field: "note", message: "A pin with no checklist item needs a note."))
        }
        if photos.isEmpty && !ReasonText.isValid(photoNullReason) {
            p.append(FormProblem(field: "photos", message: "Take a photo, or say why there is none."))
        }
        return p
    }

    /// The pin this form describes. Fields that don't belong to the chosen status are left out.
    public func build(number: Int, engineerID: String, now: Date) -> DrawingPin {
        let different = itemID != nil && status == .different && !elementIDs.isEmpty
        return DrawingPin(
            id: original?.id ?? DrawingPin.id(number: number), number: original?.number ?? number,
            drawingFileID: drawing.fileID, page: page, xFrac: xFrac, yFrac: yFrac,
            itemID: itemID, status: itemID == nil ? nil : status,
            values: different ? values : nil,
            reason: itemID != nil && status == .cantVerify ? ReasonText.clean(reason) : nil,
            photos: photos, photoNullReason: photos.isEmpty ? ReasonText.clean(photoNullReason) : nil,
            elementIDs: different ? elementIDs : [],
            recordedBy: engineerID, recordedAt: Timestamps.string(now), note: note.nonEmpty.map(ReasonText.clean))
    }
}

/// The record a "different" pin points at, and the fields entered in that correction.
public struct PinCorrection: Equatable, Sendable {
    public var elementID: String
    public var values: [String: JSONValue]
    public init(elementID: String, values: [String: JSONValue]) { self.elementID = elementID; self.values = values }
}

// MARK: saving, deleting, and what the screens show

/// A downloaded drawing on the "Check drawings" step.
public struct DrawingCard: Equatable, Sendable, Identifiable {
    public var fileID: String
    public var title: String
    public var isPDF: Bool
    public var pinCount: Int
    /// "3 pins" or "No pins yet".
    public var detail: String
    public var id: String { fileID }
}

/// A checklist item in the pin sheet's picker.
public struct PinItemChoice: Equatable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var section: String
    /// Pins already on this item.
    public var pinNumbers: [Int]
    public var detail: String? {
        pinNumbers.isEmpty ? nil : "Pin\(pinNumbers.count == 1 ? "" : "s") " + pinNumbers.map(String.init).joined(separator: ", ")
    }
}

public enum DrawingPins {
    public static let stepButton = "Open drawing"
    public static let addPinButton = "Add pin"
    public static let tapHint = "Tap the place on the drawing."
    public static let outsideHint = "That tap was outside the page. Tap on the drawing."
    public static let noDrawingsLine = "No downloaded drawings for this project. Record everything with the other steps."
    public static let noteOnlyTitle = "Note only (no checklist item)"

    // MARK: the step's cards

    /// Can pins be dropped on this downloaded file? PDFs and images only.
    public static func isPinnable(_ f: CachedFile) -> Bool {
        f.downloaded && (f.isPDF || f.contentType.hasPrefix("image/"))
    }

    /// One card per downloaded drawing, in the project's order.
    public static func cards(_ files: [CachedFile], in d: VisitDraft) -> [DrawingCard] {
        files.filter(isPinnable).map { f in
            let n = d.pins.filter { $0.drawingFileID == f.fileID }.count
            return DrawingCard(fileID: f.fileID, title: f.label, isPDF: f.isPDF, pinCount: n,
                               detail: n == 0 ? "No pins yet" : "\(n) pin\(n == 1 ? "" : "s")")
        }
    }

    /// The drawing as the package describes it: Hub's file ID and the version that was downloaded. `pages` comes
    /// from the viewer (nil when it could not tell). Never the file's name.
    public static func pinned(_ f: CachedFile, pages: Int?) -> PinnedDrawing {
        var reasons: [String: String] = [:]
        if pages == nil { reasons["pages"] = "The viewer could not count the pages" }
        if f.bytes == nil { reasons["bytes"] = "Not recorded when the drawing was downloaded" }
        if f.updatedAt == nil { reasons["updated_at"] = "Not recorded when the drawing was downloaded" }
        return PinnedDrawing(fileID: f.fileID, kind: f.isPDF ? .pdf : .image, pages: pages, bytes: f.bytes,
                             updatedAt: f.updatedAt, nullReasons: reasons)
    }

    /// The pins on one page of a drawing, by number.
    public static func pins(on fileID: String, page: Int? = nil, in d: VisitDraft) -> [DrawingPin] {
        d.pins.filter { $0.drawingFileID == fileID && (page == nil || $0.page == page) }.sorted { $0.number < $1.number }
    }

    /// "Pin 3: Floor joists, as drawn".
    public static func title(_ pin: DrawingPin, in d: VisitDraft) -> String {
        guard let id = pin.itemID, let item = d.checklist.first(where: { $0.id == id }) else { return "Pin \(pin.number): note" }
        return "Pin \(pin.number): \(StepTasks.shortTitle(item)), \((pin.status?.label ?? "").lowercased())"
    }

    // MARK: the item picker

    /// The checklist items a pin can be about: every open item, items that already have a pin (one item may have
    /// several), and the item of the pin being edited. Office questions are answered on their own step, never by a
    /// pin, and so are items a drawing can't show (D-R3-2: location and time, photos, room scans). `search` filters by the plain title, the checklist's own title and the section.
    public static func itemChoices(_ d: VisitDraft, editing: DrawingPin? = nil, search: String = "") -> [PinItemChoice] {
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return d.checklist.compactMap { item in
            guard PinRules.canPin(item) else { return nil }
            let mine = d.pins.filter { $0.itemID == item.id }.map(\.number).sorted()
            guard ItemState.of(item, in: d) == .missing || !mine.isEmpty || editing?.itemID == item.id else { return nil }
            let title = StepTasks.shortTitle(item)
            if !q.isEmpty, !"\(title) \(item.title) \(item.section)".lowercased().contains(q) { return nil }
            return PinItemChoice(id: item.id, title: title, section: item.section, pinNumbers: mine)
        }
    }

    // MARK: "different": the item's own typed form

    /// The typed form a "different" pin uses for this item: the action of the card that stands for the item on its
    /// step (so the fields are exactly the checklist item's). Nil when the item has no typed form (a photo item, a
    /// hand-ticked extra) or the form can't be opened yet: then the difference is said in the pin's note.
    public static func correctionAction(for itemID: String, in d: VisitDraft) -> StepTask.Action? {
        guard let item = d.checklist.first(where: { $0.id == itemID }), let step = VisitStep.step(for: item),
              let task = StepTasks.groups(step, in: d).flatMap(\.tasks).first(where: { $0.itemIDs.contains(itemID) }),
              task.blocked == nil else { return nil }
        switch task.action {
        case .gps, .photo, .scan, .walls, .bearingWalls, .question, .markDone, .yard, .framingPlan: return nil
        default: return task.action
        }
    }

    /// What a typed form changed between two states of the visit: the record that is new or whose values changed,
    /// and the value fields that now hold a value they did not hold before. Nil when no record changed (the form
    /// was cancelled). A new record wins over a changed one (a wall type also updates its walls).
    public static func correction(before: VisitDraft, after: VisitDraft) -> PinCorrection? {
        let old = Dictionary(before.recordTrees().map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        var changed: [(isNew: Bool, correction: PinCorrection)] = []
        for r in after.recordTrees() {
            let was = old[r.key]
            var entered: [String: JSONValue] = [:]
            for f in r.valueFields {
                guard let v = r.fields[f], !v.isNull, v != was?.fields[f] else { continue }
                // A value the form fills in by itself (1 ply, 1 layer) is not something the engineer entered.
                if was == nil, ItemEvidence.prefilledFields.contains(f) { continue }
                entered[f] = v
            }
            if !entered.isEmpty { changed.append((was == nil, PinCorrection(elementID: r.id, values: entered))) }
        }
        return (changed.first(where: \.isNew) ?? changed.first)?.correction
    }

    // MARK: saving and deleting

    static let lockedMessage = "This visit is finished and locked. Start a correction to change it."

    /// Check and save a pin (journaled), then bring the checklist in step (`PinClosing`, through `AutoProgress`).
    /// A pin that did not change is not written again, so a carried pin keeps who recorded it and when.
    @discardableResult
    public static func save(_ form: PinForm, writer: VisitWriter, engineerID: String, now: Date = Date(),
                            log: FlowLog = NoFlowLog()) throws -> DrawingPin {
        let d = writer.draft
        if d.state == .sealed { throw FormErrors([FormProblem(field: "", message: lockedMessage)]) }
        let problems = form.problems(in: d)
        guard problems.isEmpty else { throw FormErrors(problems) }
        var pin = form.build(number: d.nextPinNumber, engineerID: engineerID, now: now)
        if let o = form.original {
            var same = pin
            same.recordedBy = o.recordedBy; same.recordedAt = o.recordedAt; same.carriedFromVisit = o.carriedFromVisit
            if same == o { return o }
            pin.id = o.id; pin.number = o.number
        }
        do { try writer.apply(.upsertPin(pin, drawing: form.drawing)) } catch VisitChangeError.pinOutsidePage {
            throw FormErrors([FormProblem(field: "place", message: "The pin is not on the page. Tap the drawing again.")])
        }
        try AutoProgress.apply(writer)
        log.log(form.original == nil ? .capturePinAdded : .capturePinChanged, logFields(pin, writer.draft))
        return pin
    }

    /// Delete a pin. Its checklist item reopens unless something else still closes it. A record that a
    /// "different" pin saved stays: it is a real measurement (delete it on its own step if it was a mistake).
    public static func remove(_ id: String, writer: VisitWriter, log: FlowLog = NoFlowLog()) throws {
        if writer.draft.state == .sealed { throw FormErrors([FormProblem(field: "", message: lockedMessage)]) }
        guard let pin = writer.draft.pins.first(where: { $0.id == id }) else { return }
        try writer.apply(.removePin(id: id))
        try AutoProgress.apply(writer)
        log.log(.capturePinRemoved, logFields(pin, writer.draft))
    }

    /// IDs and counts only: never the place, the drawing's name, a value, a reason or a note.
    static func logFields(_ pin: DrawingPin, _ d: VisitDraft) -> [String: String] {
        var f = ["visit_id": d.visitID, "pin_id": pin.id, "status": pin.status?.rawValue ?? "note",
                 "photos": "\(pin.photos.count)", "pins": "\(d.pins.count)"]
        if let item = pin.itemID { f["item_id"] = item }
        if let pn = d.project.projectNumber { f["project_number"] = pn }
        return f
    }

    // MARK: review

    /// Pins that can't go into the package as they are (e.g. the only photo was deleted), in plain words.
    public static func sealBlockers(_ d: VisitDraft) -> [String] {
        let drawings = Dictionary((d.drawingPins?.drawings ?? []).map { ($0.fileID, $0) }, uniquingKeysWith: { a, _ in a })
        return d.pins.flatMap { pin -> [String] in
            guard let drawing = drawings[pin.drawingFileID] else { return ["Pin \(pin.number): its drawing is missing. Delete the pin and add it again."] }
            return PinForm(editing: pin, drawing: drawing).problems(in: d).map { "Pin \(pin.number): \($0.message)" }
        }
    }

    /// "Checked on the drawings: 5 pins, 3 items closed by a pin", or nil with no pins.
    public static func reviewLine(_ d: VisitDraft) -> String? {
        let n = d.pins.count
        guard n > 0 else { return nil }
        let closed = pinClosedCount(d)
        return "Checked on the drawings: \(n) pin\(n == 1 ? "" : "s"), \(closed) item\(closed == 1 ? "" : "s") closed by a pin"
    }

    /// The line under the review's ring: "12 done · 3 skipped · 4 closed by a pin". `closed` = every item closed
    /// with a reason; the ones pins closed are named apart, because nobody skipped them.
    public static func countsLine(done: Int, closed: Int, in d: VisitDraft) -> String {
        let byPin = min(pinClosedCount(d), closed), skipped = closed - byPin
        var parts = ["\(done) done"]
        if skipped > 0 { parts.append("\(skipped) skipped") }
        if byPin > 0 { parts.append("\(byPin) closed by a pin") }
        return parts.joined(separator: " · ")
    }

    /// Items closed by pins (they count as closed, but are not "skipped").
    public static func pinClosedCount(_ d: VisitDraft) -> Int {
        d.checklist.filter { PinClosing.isPinClosed($0.id, in: d) }.count
    }
}

// MARK: how pins close checklist items

/// How a pin closes its checklist item. One rule, in one place:
///
/// 1. Evidence wins. An item is `done` only when the package itself holds the evidence (a record with a value, a
///    tagged photo, a rule in `AutoProgress`). A "different" pin saves its corrected values as a normal record, so the
///    item completes the normal way and the values live in one place.
/// 2. Otherwise, an item with a pin that is confirmed, can't-verify, or different-in-words is `closed_with_reason`.
///    The reason is written from the pins ("Confirmed as drawn: pin 3 on drawing FILE-1, page 2") and the item
///    carries `closedByPins`, so a reader can tell "confirmed against the drawing" from "could not check". The
///    drawing's value is never typed into the package: nobody entered it.
/// 3. A reason the engineer gave by hand is never replaced. An item with no pin left that pins had closed reopens.
/// 4. A pin's ID is in its item's `captures`, and nowhere else. A "different" pin's `values` always equal its record.
public enum PinClosing {
    /// Does this pin close its item by itself? (A "different" pin with a record leaves that to the record.)
    static func closes(_ pin: DrawingPin) -> Bool {
        switch pin.status {
        case .confirmed?, .cantVerify?: return true
        case .different?: return pin.elementIDs.isEmpty
        case nil: return false
        }
    }

    /// The line one pin writes into its item's reason.
    static func line(_ pin: DrawingPin) -> String {
        let place = "pin \(pin.number) on drawing \(pin.drawingFileID), page \(pin.page)"
        switch pin.status {
        case .confirmed?: return "Confirmed as drawn: \(place)"
        case .cantVerify?: return "Can't verify against the drawing: \(place): \(pin.reason ?? "")"
        case .different?:
            return pin.elementIDs.isEmpty ? "Different from the drawing: \(place), see the pin's note and photo"
                : "Different from the drawing: \(place), corrected values in \(pin.elementIDs.joined(separator: ", "))"
        case nil: return "Note: \(place)"
        }
    }

    public static func isPinClosed(_ itemID: String, in d: VisitDraft) -> Bool {
        guard let p = d.progress[itemID] else { return false }
        return p.status == .closedWithReason && !(p.closedByPins ?? []).isEmpty
    }

    /// For a step card: "Closed by pin 3" / "Closed by pins 3 and 5" when pins closed (some of) its items, and
    /// whether every one of those pins is "as drawn" (then the card shows a tick, not the "skipped" dash).
    public static func cardLabel(_ itemIDs: [String], in d: VisitDraft) -> (text: String, confirmed: Bool)? {
        let ids = itemIDs.filter { isPinClosed($0, in: d) }.flatMap { d.progress[$0]?.closedByPins ?? [] }
        let pins = d.pins.filter { ids.contains($0.id) }.sorted { $0.number < $1.number }
        guard !pins.isEmpty else { return nil }
        let numbers = pins.map { String($0.number) }
        let list = numbers.count == 1 ? numbers[0]
            : numbers.dropLast().joined(separator: ", ") + " and " + (numbers.last ?? "")
        // An item of the same card that the engineer skipped by hand keeps the card on the "skipped" dash.
        let skippedByHand = itemIDs.contains { d.progress[$0]?.status == .closedWithReason && !isPinClosed($0, in: d) }
        return ("Closed by pin\(numbers.count == 1 ? "" : "s") \(list)",
                !skippedByHand && pins.allSatisfy { $0.status == .confirmed })
    }

    /// The changes that bring the checklist (and each "different" pin's copy of its values) in step with the pins.
    /// `d` is the visit after the evidence rules ran. Empty when nothing is out of step.
    static func changes(_ d: VisitDraft) -> [VisitChange] {
        var out: [VisitChange] = []
        var pins = d.pins

        // Rule 4: a "different" pin's values are a copy of its record's.
        let stale = pins.contains { !$0.elementIDs.isEmpty }
        if stale {
            let records = d.recordTrees()
            let drawings = Dictionary((d.drawingPins?.drawings ?? []).map { ($0.fileID, $0) }, uniquingKeysWith: { a, _ in a })
            for i in pins.indices where !pins[i].elementIDs.isEmpty {
                guard let old = pins[i].values, let drawing = drawings[pins[i].drawingFileID] else { continue }
                let found = records.filter { pins[i].elementIDs.contains($0.id) }
                guard !found.isEmpty else { continue }
                // Already equal to one of the records with this ID (floors share IDs between buildings)?
                if found.contains(where: { r in old.allSatisfy { r.fields[$0.key] == nil || r.fields[$0.key] == $0.value } }) { continue }
                var now = old
                for f in old.keys { now[f] = found[0].fields[f] ?? .null }
                pins[i].values = now
                out.append(.upsertPin(pins[i], drawing: drawing))
            }
        }

        var byItem: [String: [DrawingPin]] = [:]
        for pin in pins { if let item = pin.itemID { byItem[item, default: []].append(pin) } }
        let touched = d.checklist.filter { item in
            if byItem[item.id] != nil { return true }
            guard let p = d.progress[item.id] else { return false }
            return p.closedByPins != nil || p.captures.contains(where: DrawingPin.isPinID)
        }
        guard !touched.isEmpty else { return out }

        // What each touched item would be without its pin closure: captures in step, pin-written reasons taken off.
        var probe = d
        for item in touched {
            var p = d.progress[item.id] ?? ItemProgress()
            let mine = (byItem[item.id] ?? []).sorted { $0.number < $1.number }.map(\.id)
            p.captures.removeAll { DrawingPin.isPinID($0) && !mine.contains($0) }
            for id in mine where !p.captures.contains(id) { p.captures.append(id) }
            if p.closedByPins != nil {
                if p.status == .closedWithReason { p.status = .notDone; p.reason = nil }
                p.closedByPins = nil
            }
            probe.progress[item.id] = p
        }
        // Rule 1: evidence wins. Ask the evidence rules what they make of the items now that no pin closes them.
        // The rule's own result is kept whole: it also names the evidence in `captures`.
        var byEvidence: [String: ItemProgress] = [:]
        for c in AutoProgress.evidenceChanges(probe) {
            if case .setItemProgress(let id, let p) = c, p.status == .done { byEvidence[id] = p }
        }
        for item in touched {
            var p = probe.progress[item.id] ?? ItemProgress()
            let mine = (byItem[item.id] ?? []).sorted { $0.number < $1.number }
            if p.status == .notDone {
                if let done = byEvidence[item.id] {
                    p = done; p.reason = nil; p.closedByPins = nil
                } else if PinRules.canPin(item), mine.contains(where: closes) {
                    p.status = .closedWithReason
                    p.reason = mine.map(line).joined(separator: "; ")
                    p.closedByPins = mine.map(\.id)
                }
            }
            if p != (d.progress[item.id] ?? ItemProgress()) { out.append(.setItemProgress(itemID: item.id, progress: p)) }
        }
        return out
    }
}

extension VisitSteps {
    /// The "Check drawings" step never blocks: with no drawing downloaded the visit is finished by the other
    /// steps. It shows as done once the visit has a pin.
    static func drawingsProgress(_ d: VisitDraft) -> StepProgress {
        StepProgress(step: .drawings, state: d.pins.isEmpty ? .notStarted : .done, missing: [])
    }
}
