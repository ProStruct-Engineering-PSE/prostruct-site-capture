import CaptureModels
import Foundation

/// Swift port of the key rules in tools/validator/validate_package.py, run on the draft before sealing and before
/// assembly. The Python validator stays the reference (the server and psdraft side); this catches problems on the
/// iPad while the engineer can still fix them. Empty result = fine.
public enum PackageChecker {
    static let email = try! NSRegularExpression(pattern: #"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#)
    static let phone = try! NSRegularExpression(
        pattern: #"(?<![\w.])(\+?1[\s.-]?)?\(?\d{3}\)?[\s.-]\d{3}[\s.-]\d{4}(?![\w.])"#)

    /// `fileExists` answers for package-relative paths in the visit's files ("photos/IMG_001.jpg").
    public static func check(draft d: VisitDraft, fileExists: (String) -> Bool) -> [String] {
        var p: [String] = []
        // Not linked yet is fine for sealing (a visit started from an address is linked later); the package is
        // only built and uploaded once it is linked (PackageAssembler: notLinked).
        if d.arrivalGPS == nil && !NullReason.isValid(d.arrivalGPSNullReason) {
            p.append("manifest: gps is null without a reason")
        }
        p += evidence(d)
        p += references(d, fileExists: fileExists)
        p += FramingRules.problems(d)
        p += PlangenRules.problems(d)
        p += siteAnswers(d)
        p += checklist(d)
        p += drawingPins(d)
        p += textScan(d)
        p += v2(d, fileExists: fileExists)
        return p
    }

    // MARK: null reasons and methods (Record.evidenceProblems is the shared rule)

    static func evidence(_ d: VisitDraft) -> [String] {
        let f = d.floorplan, s = d.structure, site = d.site
        var p: [String] = []
        p += f.buildings.flatMap { $0.evidenceProblems() } + f.floors.flatMap { $0.evidenceProblems() }
        p += f.wallTypes.flatMap { $0.evidenceProblems() } + f.walls.flatMap { $0.evidenceProblems() }
        p += f.openings.flatMap { $0.evidenceProblems() } + f.rooms.flatMap { $0.evidenceProblems() }
        p += s.members.flatMap { $0.evidenceProblems() } + s.foundations.flatMap { $0.evidenceProblems() }
        p += s.sheathing.flatMap { $0.evidenceProblems() } + s.hardware.flatMap { $0.evidenceProblems() }
        p += s.chimneys.flatMap { $0.evidenceProblems() } + s.roofing.flatMap { $0.evidenceProblems() }
        p += s.postSupports.flatMap { $0.evidenceProblems() }
        // Concrete strength is only ever copied from a record, and the record is named (same rule as the validator).
        for x in s.foundations {
            let source = (x.values.concreteStrengthSource ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if x.values.concreteStrengthPsi != nil && source.count < 3 {
                p.append("foundations \(x.id): concrete_strength_psi needs concrete_strength_source (the record it came from)")
            }
            if x.values.concreteStrengthPsi == nil && !source.isEmpty {
                p.append("foundations \(x.id): concrete_strength_source given without concrete_strength_psi")
            }
        }
        p += site.groundSlopes.flatMap { $0.evidenceProblems() } + site.propertyLines.flatMap { $0.evidenceProblems() }
        p += site.nearbyStructures.flatMap { $0.evidenceProblems() } + site.utilities.flatMap { $0.evidenceProblems() }
        p += d.measurements.measurements.flatMap { $0.evidenceProblems() }
        func nullRule(_ id: String, _ field: String, isNull: Bool, _ reasons: [String: String]) {
            if isNull && !NullReason.isValid(reasons[field]) { p.append("\(id): '\(field)' is null without a reason") }
            if !isNull && reasons[field] != nil { p.append("\(id): reason given for '\(field)', which has a value") }
        }
        for ph in d.photos {
            nullRule(ph.id, "gps", isNull: ph.gps == nil, ph.nullReasons)
            nullRule(ph.id, "pose", isNull: ph.pose == nil, ph.nullReasons)
            for k in ph.nullReasons.keys.sorted() where !["gps", "pose"].contains(k) { p.append("\(ph.id): null_reasons names unknown field '\(k)'") }
        }
        for n in d.notes {
            nullRule(n.id, "transcript", isNull: n.transcript == nil, n.nullReasons)
            for k in n.nullReasons.keys.sorted() where k != "transcript" { p.append("\(n.id): null_reasons names unknown field '\(k)'") }
        }
        // v2 (capture_v2.json entries, as written: photos/notes without an AR position get null + reason when the
        // package uses the shared scan frame). Blank reasons are refused like everywhere (NullReason.isValid trims).
        let v2 = V2Package(d, projectNumber: d.project.projectNumber ?? "")
        for (id, v) in (v2.photoPositions.merging(v2.notePositions) { a, _ in a }).sorted(by: { $0.key < $1.key }) {
            let r = v.nullReasons
            nullRule(id, "scan_pose", isNull: v.scanPose == nil, r)
            nullRule(id, "position", isNull: v.position == nil, r)
            if let pos = v.position {
                nullRule(id, "position.z_ft", isNull: pos.zFt == nil, r)
                nullRule(id, "position.heading_deg", isNull: pos.headingDeg == nil, r)
            } else {
                for k in ["position.z_ft", "position.heading_deg"] where r[k] != nil {
                    p.append("\(id): reason given for '\(k)', but position is null")
                }
            }
            for k in r.keys.sorted() where !V2Position.reasonKeys.contains(k) { p.append("\(id): null_reasons names unknown field '\(k)'") }
        }
        return p
    }

    // MARK: references

    static func references(_ d: VisitDraft, fileExists: (String) -> Bool) -> [String] {
        var p: [String] = []
        let f = d.floorplan
        let buildings = Set(f.buildings.map(\.id)), floors = Set(f.floors.map(\.id))
        // Floors are named per building ("first" can exist in the main house and in a detached ADU).
        let buildingFloors = Set(f.floors.map { "\($0.values.buildingID)/\($0.id)" })
        let walls = Dictionary(f.walls.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let types = Dictionary(f.wallTypes.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let measures = Dictionary(d.measurements.measurements.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        func ref(_ whereText: String, _ value: String?, _ pool: Set<String>, _ what: String) {
            if let v = value, !pool.contains(v) { p.append("\(whereText): \(what) '\(v)' does not exist in this package") }
        }
        let wallIDs = Set(walls.keys)

        var seen = Set<String>()
        for id in allIDs(d) {
            if seen.contains(id) { p.append("element ID '\(id)' is used twice") }
            seen.insert(id)
        }

        let tapeChecksOutOfScope = d.checklist.contains { $0.id == "BLD-3" && $0.modeScope != nil }
        for b in f.buildings {
            // Two tape checks per building, unless the visit mode made them optional (BLD-3 carries a mode_scope).
            if b.values.tapeCheckIDs.count < 2 && !tapeChecksOutOfScope {
                p.append("building \(b.id): needs at least 2 overall tape checks (has \(b.values.tapeCheckIDs.count))")
            }
            for t in b.values.tapeCheckIDs {
                if let m = measures[t] {
                    if m.values.kind != .tapeCheck { p.append("building \(b.id): '\(t)' is not a tape_check measurement") }
                } else {
                    p.append("building \(b.id): tape check '\(t)' not in measurements")
                }
            }
            for fl in b.values.floorIDs where !buildingFloors.contains("\(b.id)/\(fl.rawValue)") {
                p.append("building \(b.id): floor '\(fl.rawValue)' not in floors")
            }
        }
        for fl in f.floors { ref("floor \(fl.id)", fl.values.buildingID, buildings, "building") }
        for w in f.walls {
            let wh = "wall \(w.id)"
            ref(wh, w.values.buildingID, buildings, "building")
            ref(wh, "\(w.values.buildingID)/\(w.values.floorID.rawValue)", buildingFloors, "floor")
            ref(wh, w.values.wallTypeID, Set(types.keys), "wall type")
            if w.values.status == .toBeRemoved && w.values.removalSource == nil {
                p.append("\(wh): to_be_removed needs removal_source (scope text or plan sheet)")
            }
            if w.values.status == .existing && w.values.removalSource != nil {
                p.append("\(wh): an existing wall has a removal_source")
            }
            if let tid = w.values.wallTypeID, let t = types[tid], w.values.thicknessIn != t.values.thicknessIn {
                p.append("\(wh): thickness_in differs from its type \(tid)")
            }
            if w.values.start == w.values.end { p.append("\(wh): start and end are the same point") }
        }
        let elementPool = Set(allIDs(d))
        for t in f.wallTypes {
            ref("wall type \(t.id)", t.values.measuredAtWallID, wallIDs, "wall")
            ref("wall type \(t.id)", t.values.measuredAtOpeningID, elementPool, "opening")
        }
        for o in f.openings { ref("opening \(o.id)", o.values.wallID, wallIDs, "wall") }
        for r in f.rooms {
            ref("room \(r.id)", r.values.floorID.rawValue, floors, "floor")
            for w in r.values.wallIDs { ref("room \(r.id)", w, wallIDs, "wall") }
            if let sf = r.values.scanFile, !fileExists(sf) { p.append("room \(r.id): scan file '\(sf)' is missing") }
        }
        let s = d.structure
        for m in s.members {
            ref("members \(m.id)", m.values.floorID.rawValue, floors, "floor")
            ref("members \(m.id)", m.values.roomID, elementPool, "room")
        }
        for x in s.foundations { for w in x.values.wallIDs { ref("foundations \(x.id)", w, wallIDs, "wall") } }
        for x in s.sheathing { for w in x.values.wallIDs { ref("sheathing \(x.id)", w, wallIDs, "wall") } }
        for x in s.hardware { ref("hardware \(x.id)", x.values.wallID, wallIDs, "wall") }
        for x in s.chimneys { ref("chimneys \(x.id)", x.values.wallID, wallIDs, "wall") }
        for x in s.roofing { ref("roofing \(x.id)", x.values.buildingID, buildings, "building") }
        for x in s.postSupports { ref("post_supports \(x.id)", x.values.wallID, wallIDs, "wall") }
        let site = d.site
        for x in site.groundSlopes {
            ref("ground_slopes \(x.id)", x.values.nearWallID, wallIDs, "wall")
            ref("ground_slopes \(x.id)", x.values.buildingID, buildings, "building")
        }
        for x in site.propertyLines { ref("property_lines \(x.id)", x.values.fromWallID, wallIDs, "wall") }
        for x in site.nearbyStructures { ref("nearby_structures \(x.id)", x.values.fromWallID, wallIDs, "wall") }
        for x in site.utilities { ref("utilities \(x.id)", x.values.wallID, wallIDs, "wall") }
        for m in d.measurements.measurements {
            let wh = "measurement \(m.id)"
            ref(wh, m.values.wallID, wallIDs, "wall")
            ref(wh, m.values.buildingID, buildings, "building")
            if m.values.kind == .tapeCheck {
                if m.values.planLengthFt == nil && !NullReason.isValid(m.evidence.nullReasons["plan_length_ft"]) {
                    p.append("\(wh): tape_check needs plan_length_ft (or a reason)")
                }
                if let len = m.values.lengthFt, let plan = m.values.planLengthFt {
                    let diff = ((len - plan) * 12 * 100).rounded() / 100
                    if m.values.differenceIn.map({ abs($0 - diff) > 0.05 }) ?? true {
                        p.append("\(wh): difference_in should be \(diff)")
                    }
                }
            }
        }

        // Photos and notes named anywhere must exist, with their files.
        let photoIDs = Set(d.photos.map(\.id)), noteIDs = Set(d.notes.map(\.id))
        for (wh, id) in mentionedMedia(d) {
            if id.hasPrefix("IMG_") && !photoIDs.contains(id) { p.append("\(wh): photo '\(id)' is not in this visit") }
            if id.hasPrefix("NOTE_") && !noteIDs.contains(id) { p.append("\(wh): voice note '\(id)' is not in this visit") }
        }
        // Every file the draft names must be a plain package path: a "../" path would copy a file from outside the
        // visit (e.g. the engineer record) into the package (B6 app review, AS-2).
        var named = d.photos.map(\.file) + d.notes.map(\.audioFile) + d.scannedRooms.map(PackageFormat.roomScan)
        named += d.floorplan.rooms.compactMap(\.values.scanFile)
        for f in named where !RelativePath.isValid(f) { p.append("file path '\(f)' is not a valid package path") }
        for ph in d.photos where !fileExists(ph.file) { p.append("photo \(ph.id): image '\(ph.file)' is missing") }
        for n in d.notes where !fileExists(n.audioFile) { p.append("note \(n.id): audio '\(n.audioFile)' is missing") }
        for r in d.scannedRooms where !fileExists(PackageFormat.roomScan(r)) {
            p.append("room scan \(r): '\(PackageFormat.roomScan(r))' is missing")
        }
        if d.replaces == d.visitID { p.append("replaces cannot name its own visit") }
        return p
    }

    static func allIDs(_ d: VisitDraft) -> [String] {
        let f = d.floorplan, s = d.structure, site = d.site
        var ids = f.buildings.map(\.id) + f.wallTypes.map(\.id) + f.walls.map(\.id) + f.openings.map(\.id)
        ids += f.rooms.map(\.id) + s.members.map(\.id) + s.foundations.map(\.id) + s.sheathing.map(\.id)
        ids += s.hardware.map(\.id) + s.chimneys.map(\.id) + s.roofing.map(\.id) + site.groundSlopes.map(\.id)
        ids += site.propertyLines.map(\.id) + site.nearbyStructures.map(\.id) + site.utilities.map(\.id)
        ids += d.measurements.measurements.map(\.id) + s.postSupports.map(\.id)
        return ids
    }

    /// (where, ID) for every photo/note ID named by a record, the yard, an answer or a checklist item.
    static func mentionedMedia(_ d: VisitDraft) -> [(String, String)] {
        var out: [(String, String)] = []
        func ev(_ id: String, _ e: Evidence) { out += (e.photos + e.notes).map { (id, $0) } }
        let f = d.floorplan, s = d.structure, site = d.site
        f.buildings.forEach { ev($0.id, $0.evidence) }; f.floors.forEach { ev($0.id, $0.evidence) }
        f.wallTypes.forEach { ev($0.id, $0.evidence) }; f.walls.forEach { ev($0.id, $0.evidence) }
        f.openings.forEach { ev($0.id, $0.evidence) }; f.rooms.forEach { ev($0.id, $0.evidence) }
        s.members.forEach { ev($0.id, $0.evidence) }; s.foundations.forEach { ev($0.id, $0.evidence) }
        s.sheathing.forEach { ev($0.id, $0.evidence) }; s.hardware.forEach { ev($0.id, $0.evidence) }
        s.chimneys.forEach { ev($0.id, $0.evidence) }; s.roofing.forEach { ev($0.id, $0.evidence) }
        s.postSupports.forEach { ev($0.id, $0.evidence) }
        site.groundSlopes.forEach { ev($0.id, $0.evidence) }; site.propertyLines.forEach { ev($0.id, $0.evidence) }
        site.nearbyStructures.forEach { ev($0.id, $0.evidence) }; site.utilities.forEach { ev($0.id, $0.evidence) }
        d.measurements.measurements.forEach { ev($0.id, $0.evidence) }
        d.runs.forEach { ev($0.id, $0.evidence) }; d.sketches.forEach { ev($0.id, $0.evidence) }
        out += site.yard.photos.map { ("yard", $0) }
        for a in d.answers { out += a.photos.map { ("answer \(a.key)", $0) } }
        for (item, prog) in d.progress { out += prog.captures.map { ("checklist \(item)", $0) } }
        for n in d.notes { if let ph = n.photoID { out.append(("note \(n.id)", ph)) } }
        return out
    }

    // MARK: site answers

    /// Each element as its package JSON object, by ID (for "same value, two places").
    static func elementTrees(_ d: VisitDraft) -> [String: [String: JSONValue]] {
        var out: [String: [String: JSONValue]] = [:]
        func add<V>(_ list: [Record<V>]) {
            for r in list { if case .object(let o)? = try? PackageJSON.tree(r) { out[r.id] = o } }
        }
        let f = d.floorplan, s = d.structure, site = d.site
        add(f.buildings); add(f.wallTypes); add(f.walls); add(f.openings); add(f.rooms)
        add(s.members); add(s.foundations); add(s.sheathing); add(s.hardware); add(s.chimneys); add(s.roofing)
        add(s.postSupports)
        add(site.groundSlopes); add(site.propertyLines); add(site.nearbyStructures); add(site.utilities)
        add(d.measurements.measurements)
        return out
    }

    static func siteAnswers(_ d: VisitDraft) -> [String] {
        var p: [String] = []
        let elements = elementTrees(d)
        let photoIDs = Set(d.photos.map(\.id))
        var seen = Set<String>()
        for a in d.answers {
            let wh = "site answer \(a.key)"
            if seen.contains(a.key) { p.append("\(wh): key answered twice") }
            seen.insert(a.key)
            if let ans = a.answer {
                for (f, v) in ans.sorted(by: { $0.key < $1.key }) where v.isNull && !NullReason.isValid(a.nullReasons[f]) {
                    p.append("\(wh): answer field '\(f)' is null without a reason")
                }
                for f in a.nullReasons.keys.sorted() where !(ans[f]?.isNull ?? false) {
                    p.append("\(wh): null_reasons['\(f)'] but that field is not a null answer field")
                }
                if a.method == nil && ans.values.contains(where: { !$0.isNull }) { p.append("\(wh): answer has values but no method") }
                for (f, m) in a.methodByField where m == a.method { p.append("\(wh): method_by_field['\(f)'] repeats the main method") }
                for eid in a.elementIDs {
                    guard let el = elements[eid] else {
                        p.append("\(wh): element '\(eid)' does not exist in this package"); continue
                    }
                    for (f, v) in ans.sorted(by: { $0.key < $1.key }) {
                        if let ev = el[f], ev != v {
                            p.append("\(wh): '\(f)' differs from element \(eid): the two must match")
                        }
                    }
                }
            } else if !NullReason.isValid(a.nullReason) {
                p.append("\(wh): answer is null without null_reason")
            }
            for ph in a.photos where !photoIDs.contains(ph) { p.append("\(wh): photo '\(ph)' not in this visit") }
        }
        if let qs = d.questions {
            if let pn = d.project.projectNumber, qs.projectNumber != pn {
                p.append("site answers: question set is for project \(qs.projectNumber), not \(pn)")
            }
            let byKey = Dictionary(d.answers.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
            for q in qs.siteVisitQuestions {
                guard let a = byKey[q.key] else {
                    p.append("site answer \(q.key): site-visit question not answered (answer it, or null with a reason)")
                    continue
                }
                p += a.problems(for: q).map { "site answer \(q.key): \($0)" }
            }
        }
        return p
    }

    // MARK: checklist

    static func checklist(_ d: VisitDraft) -> [String] {
        var p: [String] = []
        for item in PackageAssembler.checklistFile(d).items {
            if item.required && item.status == .notDone {
                p.append("checklist \(item.id): required item not done and no reason")
            }
            if item.status == .closedWithReason && (item.reason ?? "").trimmingCharacters(in: .whitespaces).isEmpty {
                p.append("checklist \(item.id): closed_with_reason without a reason")
            }
            // Visit modes (same rules as the Python validator).
            // D-JT-6: optional_for_job_type only on an item the job type makes optional, in any mode.
            if item.modeScope == .optionalForJobType {
                if let e = d.checklist.first(where: { $0.id == item.id }), !JobTypeRules.isOptional(e, for: d.project.jobType) {
                    p.append("checklist \(item.id): mode_scope optional_for_job_type on an item this job type does not make optional")
                }
            } else if item.modeScope != nil {
                if d.mode == .full { p.append("checklist \(item.id): mode_scope on an item of a full visit") }
                else if let e = d.checklist.first(where: { $0.id == item.id }), !VisitModeRules.isOptional(e, in: d.mode) {
                    p.append("checklist \(item.id): mode_scope on an item this visit mode does not make optional")
                }
            }
            if item.modeScope != nil {
                if item.required { p.append("checklist \(item.id): mode_scope on a required item") }
                if item.status == .notDone { p.append("checklist \(item.id): out of scope for the mode but no reason") }
            }
        }
        return p
    }

    // MARK: no emails or phone numbers in any text

    static func textScan(_ d: VisitDraft) -> [String] {
        var p: [String] = []
        func scan(_ v: JSONValue, _ wh: String) {
            switch v {
            case .string(let s):
                let r = NSRange(s.startIndex..., in: s)
                if email.firstMatch(in: s, range: r) != nil { p.append("\(wh): looks like an email address") }
                if phone.firstMatch(in: s, range: r) != nil { p.append("\(wh): looks like a phone number") }
            case .array(let a): for (i, x) in a.enumerated() { scan(x, "\(wh)[\(i)]") }
            case .object(let o): for (k, x) in o.sorted(by: { $0.key < $1.key }) { scan(x, "\(wh).\(k)") }
            default: break
            }
        }
        func tree<T: Encodable>(_ v: T, _ wh: String) { if let t = try? PackageJSON.tree(v) { scan(t, wh) } }
        tree(d.floorplan, "floorplan.json"); tree(d.structure, "structure.json"); tree(d.site, "site.json")
        tree(d.measurements, "measurements.json"); tree(PackageAssembler.checklistFile(d), "checklist.json")
        tree(PackageAssembler.siteAnswersFile(d), "site_answers.json")
        if let pins = d.drawingPinsFile { tree(pins, PackageFormat.drawingPins) }
        if let framing = d.framingPlanFile { tree(framing, "framing_plan.json") }
        if let pg = d.plangenFieldsFile { tree(pg, PackageFormat.plangenFields) }
        for ph in d.photos { tree(ph, "photos/\(ph.id).json") }
        for n in d.notes { tree(n, "notes/\(n.id).json") }
        if let f = d.scanFrames { tree(f, PackageFormat.scanFrames) }
        for m in d.meshes { tree(m, PackageFormat.meshMeta(m.id)) }
        for v in d.videos { tree(v, PackageFormat.videoMeta(v.id)) }
        scan(.string(d.project.address), "manifest.json.address")
        scan(.string(d.engineer.name), "manifest.json.visited_by.name")
        return p
    }
}
