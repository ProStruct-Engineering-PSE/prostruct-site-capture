import CaptureModels
import Foundation

/// The rules of plangen_fields.json (D-PG-9): wall line, tape-check corners, member use and ends, chimney point.
/// Swift copy of `check_plangen_fields` in tools/validator/validate_package.py, with the same messages; the parity
/// test (PlangenParityTests) keeps the two in step. Checked on the file the package would get, so entries the file
/// leaves out (records that are gone) are not reported. Empty = fine.
public enum PlangenRules {
    public static let file = PackageFormat.plangenFields

    public static func problems(_ d: VisitDraft) -> [String] {
        guard let f = d.plangenFieldsFile else { return [] }
        return problems(f, d)
    }

    static func problems(_ f: PlangenFieldsFile, _ d: VisitDraft) -> [String] {
        var p: [String] = []
        let buildings = Set(d.floorplan.buildings.map(\.id))
        let walls = Set(d.floorplan.walls.map(\.id))
        let posts = Set(d.structure.members.filter { $0.values.type == .post }.map(\.id))
        for w in f.walls {
            let wh = "\(file) wall \(w.id)"
            if w.wallLine == .face && w.faceSide == nil { p.append("\(wh): wall_line 'face' needs face_side (left or right)") }
        }
        for t in f.tapeChecks {
            let wh = "\(file) tape check \(t.id)"
            for (key, value) in [("from_corner", t.fromCorner), ("to_corner", t.toCorner)] {
                guard let value else { continue }
                guard TapeCorner.isValid(value), let dot = value.lastIndex(of: ".") else {
                    p.append("\(wh): \(key) '\(value)' is not a corner name"); continue
                }
                let owner = String(value[..<dot]), corner = String(value[value.index(after: dot)...])
                if corner == "start" || corner == "end" {
                    if !walls.contains(owner) { p.append("\(wh): \(key) names wall \(owner), which does not exist") }
                } else if !buildings.contains(owner) {
                    p.append("\(wh): \(key) names building \(owner), which does not exist")
                }
            }
        }
        for m in f.members {
            guard let ends = m.ends else { continue }
            for (key, ref) in [("start", ends.start), ("end", ends.end)] {
                guard let ref else { continue }
                if !walls.contains(ref) && !posts.contains(ref) {
                    p.append("\(file) member \(m.id): ends.\(key) '\(ref)' is not a wall or a post in this package")
                }
            }
        }
        for c in f.chimneys where !buildings.contains(c.buildingID) {
            p.append("\(file) chimney \(c.id): building \(c.buildingID) does not exist")
        }
        return p
    }
}
