import CaptureModels
import FloorPlan
import Foundation

// C-04 The visit flow: the field workflow as steps, and how complete each one is. Steps are a guide, not a lock:
// the engineer can open any step at any time (e.g. come back to Wall types after scanning the room with the opening).

public enum VisitStep: String, CaseIterable, Identifiable, Sendable {
    /// `drawings` ("Check drawings") exists only in a check-existing-drawings visit (`VisitSteps.onlyInModes`).
    /// `scans3D` ("3D scans and video", v2) exists only with the setting "3D scans and video (v2 test)" on, and is then
    /// an optional step in every visit mode (D-V2M-1).
    case arrive, building, drawings, rooms, wallTypes, structure, site, utilities, scans3D, measurements, questions, review
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .arrive: return "Arrive"
        case .building: return "Building setup"
        case .drawings: return "Check drawings"
        case .wallTypes: return "Wall types"
        case .rooms: return "Rooms"
        case .structure: return "Structure"
        case .site: return "Site"
        case .utilities: return "Utilities"
        case .scans3D: return "3D scans and video"
        case .measurements: return "Tape checks"
        case .questions: return "Office questions"
        case .review: return "Review and finish"
        }
    }

    /// One or two plain sentences shown at the top of the step.
    public var help: String {
        switch self {
        case .arrive:
            return "GPS, date and time are recorded for you. Take a photo of the street front and one of the address number."
        case .building:
            return "\"Main house\" is set up for you. Pick the outside corner every distance is measured from (the origin), "
                + "which way x and y run, and the north angle (or why you couldn't get it). Then each floor's level and depth."
        case .drawings:
            return "Open a drawing, tap Add pin, then tap the place you checked. Say if it is as drawn, different, "
                + "or can't be verified, and take a photo. A pin can close a checklist item."
        case .wallTypes:
            return "Measure each kind of wall once, at a door or window, so the thickness is exact. Say if finishes "
                + "(drywall, plaster, siding) are included, and the stud size if you can see it."
        case .rooms:
            return "Scan each room, then give every wall a type (or say why not). Mark a wall \"to be removed\" only "
                + "when the scope or a plan sheet says so. Bearing only if confirmed."
        case .structure:
            return "Framing, foundation, sheathing, hardware, roof and chimney. Every value is measured, or "
                + "\"can't check\" with a reason."
        case .site:
            return "Ground slope next to the building, each property line (and how you know where it is: a fence "
                + "is not always the line), and anything within about 10 ft."
        case .utilities:
            return "Electrical panel, water heater and gas meter: a photo, a note, and the wall each is on."
        case .scans3D:
            return "Optional evidence: mesh scans of the exterior, attic or crawl space, and video with the iPad's "
                + "position. Stop and save often; a crash loses the scan in progress."
        case .measurements:
            return "Tape at least 2 overall dimensions per building. They check the scan's scale."
        case .questions:
            return "Questions the office asked about this project. Answer each, or say why it can't be answered."
        case .review:
            return "Fix what is still missing (tap a line to go there). Then finish and lock the visit: nothing can change after that."
        }
    }

    /// Standard checklist sections this step covers (docs/CHECKLIST.md). Items in other sections (e.g. Fable's)
    /// show in Review.
    public var sections: Set<String> {
        switch self {
        case .arrive: return ["Arrive"]
        case .building: return ["Building", "Floors"]
        case .drawings: return []
        case .wallTypes: return ["Wall types"]
        case .rooms: return ["Rooms", "Walls"]
        case .structure: return ["Framing", "Foundation", "Lateral", "Roof", "Damage"]
        case .site: return ["Site", "Work area"]
        case .utilities: return ["Utilities"]
        case .scans3D: return []
        case .measurements: return []
        case .questions: return ["Plan gen questions"]
        case .review: return []
        }
    }

    /// Items that belong to a different step than their section says.
    /// Job-type extras go to the step where the engineer is standing when they can do them.
    static let itemOverrides: [String: VisitStep] = [
        "BLD-3": .measurements,
        "ADU-1": .site, "ADU-2": .site, "ADU-3": .site, "ADU-4": .site, "ADU-5": .structure, "ADU-6": .structure,
        "GC-1": .structure, "GC-2": .structure, "GC-3": .structure, "GC-4": .structure, "GC-5": .structure,
        "ADD-1": .structure, "ADD-2": .structure, "REM-1": .structure, "REM-2": .structure, "REM-3": .structure,
        "GC-6": .structure, "GC-7": .structure, "REM-4": .structure,
        // D-JT-4 (DRAFT extras): the deck and the retaining wall are recorded on the Structure step; the ground around
        // a retaining wall on the Site step; the unpermitted work of a legalization on the Structure step.
        "DCK-1": .structure, "DCK-2": .structure, "DCK-3": .structure, "DCK-4": .structure, "DCK-5": .structure,
        "DCK-6": .structure, "DCK-7": .structure,
        "RW-1": .structure, "RW-2": .structure, "RW-3": .site, "RW-4": .site, "RW-5": .structure, "RW-6": .structure,
        "LEG-1": .structure,
    ]

    /// D-JT-6: steps a job type makes optional as a whole (every standard item on them is optional for that job
    /// type). They show under "Optional for this visit" like a mode's optional steps.
    static func optionalSteps(for jobType: JobType) -> Set<VisitStep> {
        switch jobType {
        case .deckPatioPorch, .retainingWall: return [.rooms, .wallTypes, .utilities, .measurements]
        default: return []
        }
    }

    public static func step(for item: ChecklistEntry) -> VisitStep? {
        if let s = itemOverrides[item.id] { return s }
        if item.source == .planGen { return .questions }
        return allCases.first { $0.sections.contains(item.section) }
    }
}

/// How an item stands.
public enum ItemState: Equatable, Sendable {
    case done
    case closedWithReason(String)
    case missing

    public static func of(_ item: ChecklistEntry, in d: VisitDraft) -> ItemState {
        let p = d.progress[item.id] ?? ItemProgress()
        switch p.status {
        case .done: return .done
        case .closedWithReason: return ReasonText.isValid(p.reason) ? .closedWithReason(p.reason ?? "") : .missing
        case .notDone: return .missing
        }
    }

    public var isClosed: Bool { self != .missing }
}

public enum StepState: Equatable, Sendable {
    case notStarted
    case inProgress
    case done
}

public struct StepProgress: Equatable, Sendable, Identifiable {
    public var step: VisitStep
    public var state: StepState
    /// What is still missing, in plain words.
    public var missing: [String]
    /// The visit mode made this whole step optional (listed under "Optional for this visit", not counted).
    public var optionalForMode: Bool
    public var id: String { step.rawValue }
    public init(step: VisitStep, state: StepState, missing: [String], optionalForMode: Bool = false) {
        self.step = step; self.state = state; self.missing = missing; self.optionalForMode = optionalForMode
    }
}

/// Walls the scan merge has not had assigned yet carry this reason (shared with Agent B's merge).
public enum WallAssignment {
    public static let pendingReason = "Not assigned yet"

    public static func isAssigned(_ w: Record<WallValues>) -> Bool {
        if w.values.wallTypeID != nil { return true }
        guard let r = w.evidence.nullReasons["wall_type_id"] else { return false }
        return r != pendingReason
    }
}

public enum VisitSteps {
    /// Every step of the visit's mode: the ones to work through in order, then the optional ones
    /// (`optionalForMode`). See `steps(for:v2Enabled:)` in VisitModes.swift. "3D scans and video" only with the v2
    /// setting on (D-29, D-V2M-1), so with it off the list is exactly the one without v2.
    public static func progress(_ d: VisitDraft, review: ReviewOutcome? = nil, v2Enabled: Bool = false) -> [StepProgress] {
        plan(d, v2Enabled: v2Enabled).all.map { progress(of: $0, in: d, review: review) }
    }

    public static func progress(of step: VisitStep, in d: VisitDraft, review: ReviewOutcome? = nil) -> StepProgress {
        var missing: [String] = []
        var started = false
        let items = d.checklist.filter { VisitStep.step(for: $0) == step }
        for i in items {
            let s = ItemState.of(i, in: d)
            if s.isClosed { started = true } else if i.required { missing.append(i.title) }
        }
        let fp = d.floorplan
        switch step {
        case .drawings: return drawingsProgress(d)
        case .arrive:
            if d.arrivalGPS != nil || d.arrivalGPSNullReason != nil { started = true } else if
                let gps = items.first(where: { $0.id == Arrive.gpsItem }) {
                // One line, not two: the checklist's GPS item stands for it, first in the list.
                if let at = missing.firstIndex(of: gps.title) {
                    missing.remove(at: at)
                    missing.insert(Arrive.gpsText, at: 0)
                }
            } else {
                missing.insert(Arrive.gpsText, at: 0)
            }
        case .building:
            if fp.buildings.isEmpty { missing.insert("Building origin and x/y directions", at: 0) }
            for b in fp.buildings {
                if BuildingSetup.hasOriginWords(b) || b.values.northAngleDeg != nil { started = true }
                let floorsNeeded = d.isRequired("FL-1") || d.isRequired("FL-2", else: false)
                for f in b.values.floorIDs where floorsNeeded && !fp.floors.contains(where: { $0.id == f.rawValue }) {
                    missing.append("\(b.values.name): \(f.label.lowercased()) details")
                }
            }
        case .wallTypes:
            if !d.isRequired("WT-1") {
                // The mode made wall types optional: nothing is demanded, with or without a scan.
                if !fp.wallTypes.isEmpty { started = true }
            } else if fp.wallTypes.isEmpty {
                missing.insert(fp.walls.isEmpty ? "Wall types (scan a room first, then pick the wall you measured at)"
                                                : "At least one wall type", at: 0)
            } else { started = true }
            // Walls get their type here, after the types are measured (the Rooms step comes first).
            let unassigned = fp.walls.filter { !WallAssignment.isAssigned($0) }
            if !unassigned.isEmpty, d.isRequired("WT-1") {
                missing.append("Give a wall type (or a reason) to \(unassigned.count) wall\(unassigned.count == 1 ? "" : "s")")
            }
        case .rooms:
            if !fp.rooms.isEmpty { started = true } else if d.isRequired("RM-1") { missing.insert("Scan at least one room", at: 0) }
            for r in fp.rooms where d.isRequired("RM-2") && r.values.ceilingHeightFt == nil
                && r.evidence.nullReasons["ceiling_height_ft"] == nil {
                missing.append("\(r.values.name): ceiling height")
            }
            // A3: outline gaps, possible furniture, overlapping rooms
            if d.isRequired("RM-1") { missing += FloorPlanChecks.roomsMissing(d) }
        case .structure:
            let s = d.structure
            if !(s.members.isEmpty && s.foundations.isEmpty && s.roofing.isEmpty) { started = true }
        case .site:
            if !d.site.groundSlopes.isEmpty || !d.site.propertyLines.isEmpty { started = true }
        case .utilities:
            if !d.site.utilities.isEmpty { started = true }
        case .scans3D:
            // Optional evidence in every visit mode (D-V2M-1): done once anything was captured, never "missing",
            // never counted in "n of N steps done".
            let any = !d.meshes.isEmpty || !d.videos.isEmpty
            return StepProgress(step: step, state: any ? .done : .notStarted, missing: [], optionalForMode: true)
        case .measurements:
            let needed = d.isRequired("BLD-3")
            if fp.buildings.isEmpty, needed { missing.append("Set up the building first") }
            for b in fp.buildings {
                let n = d.measurements.measurements.filter {
                    $0.values.kind == .tapeCheck && $0.values.buildingID == b.id && $0.values.lengthFt != nil
                }.count
                if n > 0 { started = true }
                if n < 2, needed { missing.append("\(b.values.name): \(n) of 2 measured") }
            }
        case .questions:
            let list = QuestionListModel(draft: d)
            if list.rows.contains(where: { $0.state != .open }) { started = true }
            // Question items are already listed above by title; nothing extra.
        case .review:
            if d.state == .sealed { return StepProgress(step: step, state: .done, missing: []) }
            missing = review?.blocking ?? []
            return StepProgress(step: step, state: .inProgress, missing: missing)
        }
        let optional = plan(d).optional.contains(step)
        // An optional step nobody touched is "not started", never ticked as done.
        let state: StepState = missing.isEmpty && (started || !optional) ? .done : (started ? .inProgress : .notStarted)
        return StepProgress(step: step, state: state, missing: missing, optionalForMode: optional)
    }
}

/// Keeps rule-decided items in step with the data (`ItemEvidence`): marks an item done when the data shows it done
/// (e.g. ARR-3 once GPS/time are recorded, BLD-3 once every building has 2 tape checks WITH a length), and back to
/// "not done" when the data no longer does (a value removed, a record deleted). Value items (e.g. FN-3) follow their
/// linked records the same way. Never touches an item the engineer closed with a reason.
public enum AutoProgress {
    /// Every change that brings the checklist in step with the data: the evidence rules, then how drawing pins
    /// close items (`PinClosing`, which never overrides evidence or a reason the engineer gave).
    public static func changes(_ d: VisitDraft) -> [VisitChange] {
        let out = evidenceChanges(d)
        // Only a visit with pins (or an item that pins once closed) has anything more to do.
        guard d.drawingPins != nil else { return out }
        var after = d
        for c in out { try? c.apply(to: &after) }
        return out + PinClosing.changes(after)
    }

    /// The evidence rules alone (see `ItemEvidence`).
    static func evidenceChanges(_ d: VisitDraft) -> [VisitChange] {
        var out: [VisitChange] = []
        let ids = Set(d.checklist.map(\.id))
        /// Set a rule item to what the rule says.
        func rule(_ id: String, _ holds: Bool, _ captures: [String]) {
            guard ids.contains(id) else { return }
            var p = d.progress[id] ?? ItemProgress()
            switch p.status {
            case .notDone where holds:
                for c in captures where !p.captures.contains(c) { p.captures.append(c) }
                p.status = .done; p.reason = nil
                out.append(.setItemProgress(itemID: id, progress: p))
            case .done where !holds:
                p.status = .notDone
                out.append(.setItemProgress(itemID: id, progress: p))
            default: break
            }
        }
        func photos(tagged item: String) -> [String] {
            d.photos.filter { $0.checklistItemIDs.contains(item) }.map(\.id)
        }
        for item in ["ARR-1", "ARR-2", "WA-1", "DM-1"] {
            let p = photos(tagged: item)
            rule(item, !p.isEmpty, p)
        }
        rule("ARR-3", d.arrivalGPS != nil || d.arrivalGPSNullReason != nil, [])
        let fp = d.floorplan
        rule("BLD-1", !fp.buildings.isEmpty && fp.buildings.allSatisfy(BuildingSetup.hasOriginWords), fp.buildings.map(\.id))
        rule("BLD-2", !fp.buildings.isEmpty && fp.buildings.allSatisfy { $0.values.northAngleDeg != nil },
             fp.buildings.map(\.id))
        let tape = ItemEvidence.realTapeChecks(d)
        rule("BLD-3", !fp.buildings.isEmpty && ItemEvidence.tapeCheckShortfall(d).isEmpty, tape.map(\.id))
        rule("WT-1", !fp.wallTypes.isEmpty && fp.wallTypes.allSatisfy { $0.values.thicknessIn != nil },
             fp.wallTypes.map(\.id))
        // A3: RM-1 also waits for every room outline gap, possible furniture piece and room overlap.
        rule("RM-1", !d.scannedRooms.isEmpty && RoomGaps.unresolved(in: d).isEmpty, d.scannedRooms)
        rule("RM-2", !fp.rooms.isEmpty && fp.rooms.allSatisfy { $0.values.ceilingHeightFt != nil }, fp.rooms.map(\.id))
        let floorsDone = !fp.buildings.isEmpty && fp.buildings.allSatisfy { b in
            b.values.floorIDs.allSatisfy { f in
                fp.floors.contains { $0.id == f.rawValue && ($0.values.levelFt != nil || $0.values.floorDepthIn != nil) }
            }
        }
        rule("FL-1", floorsDone, fp.floors.map(\.id))
        // Round 3. A value on every record, or a reason where it can't be had, and at least one real value.
        let finishes = fp.buildings.filter { $0.values.exteriorWallFinish != nil }
        rule("BLD-4", !finishes.isEmpty && fp.buildings.allSatisfy {
            $0.values.exteriorWallFinish != nil || $0.evidence.nullReasons["exterior_wall_finish"] != nil
        }, finishes.map(\.id))
        let plates = fp.floors.filter { $0.values.plateHeightFt != nil }
        let platesClosed = fp.buildings.allSatisfy { b in
            b.values.floorIDs.allSatisfy { f in
                fp.floors.contains {
                    $0.id == f.rawValue && ($0.values.plateHeightFt != nil || $0.evidence.nullReasons["plate_height_ft"] != nil)
                }
            }
        }
        rule("FL-2", !plates.isEmpty && platesClosed, plates.map(\.id))
        let attics = fp.floors.filter { $0.values.atticClearHeightFt != nil }
        rule("GC-7", !attics.isEmpty, attics.map(\.id))
        let slopes = d.site.groundSlopes.filter { $0.values.dropFt != nil }
        rule("ST-1", !slopes.isEmpty, slopes.map(\.id))
        let lines = d.site.propertyLines.filter { $0.values.distanceFt != nil }
        rule("ST-2", !lines.isEmpty, lines.map(\.id))
        let near = d.site.nearbyStructures.filter { $0.values.distanceFt != nil }
        rule("ST-3", !near.isEmpty, near.map(\.id))
        rule("ST-4", !d.site.yard.photos.isEmpty, d.site.yard.photos)
        for kind in UtilityKind.allCases {
            let us = d.site.utilities.filter { $0.values.kind == kind && $0.values.wallID != nil }
            rule(kind.checklistItemID, !us.isEmpty, us.flatMap { [$0.id] + $0.evidence.photos })
        }
        rule("RF-2", fp.floors.contains { $0.values.roofSlopeInPerFt != nil },
             fp.floors.filter { $0.values.roofSlopeInPerFt != nil }.map(\.id))
        let bearing = fp.walls.filter { $0.values.bearing != nil }
        rule("FR-4", !bearing.isEmpty, bearing.map(\.id))
        // Photo items that no rule covers (e.g. job-type extras like ADU-3): a tagged photo completes them.
        for item in d.checklist where item.how == .photo && !ItemEvidence.isRuled(item.id) && item.source != .planGen {
            let p = photos(tagged: item.id)
            guard !p.isEmpty, (d.progress[item.id]?.status ?? .notDone) == .notDone else { continue }
            var prog = d.progress[item.id] ?? ItemProgress()
            for c in p where !prog.captures.contains(c) { prog.captures.append(c) }
            prog.status = .done; prog.reason = nil
            out.append(.setItemProgress(itemID: item.id, progress: prog))
        }
        // Value items follow their linked records.
        for item in d.checklist where ItemEvidence.isValueItem(item) {
            guard var p = d.progress[item.id], !p.captures.isEmpty else { continue }
            let supported = ItemEvidence.isSupported(item, in: d)
            if p.status == .done && !supported {
                p.status = .notDone
                out.append(.setItemProgress(itemID: item.id, progress: p))
            } else if p.status == .notDone && supported {
                p.status = .done; p.reason = nil
                out.append(.setItemProgress(itemID: item.id, progress: p))
            }
        }
        return out
    }

    /// Apply the changes (after any save). Ignored on a sealed visit.
    public static func apply(_ writer: VisitWriter) throws {
        guard writer.draft.state == .inProgress else { return }
        for c in changes(writer.draft) { try writer.apply(c) }
    }
}

/// Where the device is. The app wires this to CoreLocation (NEEDS DEVICE TEST).
public protocol LocationProviding {
    func currentFix() async -> GPSFix?
}

/// The Arrive step: GPS, date and time recorded automatically; two photos.
public enum Arrive {
    public static let streetFrontItem = "ARR-1"
    public static let addressNumberItem = "ARR-2"
    /// The standard item for GPS, date and time (completed by `record`).
    public static let gpsItem = "ARR-3"
    /// How that line reads on screen.
    public static let gpsText = "GPS, date and time"
    public static let noFixReason = "No GPS fix at arrival"

    /// Record the arrival. With no GPS fix, a reason is written instead (never a guessed position).
    public static func record(_ writer: VisitWriter, fix: GPSFix?, reason: String = noFixReason, now: Date) throws {
        if fix == nil && !ReasonText.isValid(reason) { throw FormErrors([FormProblem(field: "gps", message: "Say why there is no GPS.")]) }
        try writer.apply(.setArrival(gps: fix, nullReason: fix == nil ? ReasonText.clean(reason) : nil,
                                     at: Timestamps.string(now)))
        try AutoProgress.apply(writer)
    }

    /// A fix too vague to place the house is kept, with its accuracy; the screen shows this hint.
    public static func accuracyHint(_ fix: GPSFix) -> String? {
        fix.accuracyM > 50 ? "GPS is rough (about \(Int(fix.accuracyM)) m). Step outside and try again if you can." : nil
    }
}
