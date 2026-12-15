import CaptureModels
import Foundation
@testable import FloorPlan

// Hand-built scans. Feet are turned into metres so expected values read as round feet.
let ft = WorldTransform.metresPerFoot
let engineer = "ENG-0007"
let at = "2026-12-18T17:12:00Z"

func p(_ xFt: Double, _ yFt: Double) -> Vec2 { Vec2(xFt * ft, yFt * ft) }

func scanWall(_ id: String, _ a: Vec2, _ b: Vec2, heightFt: Double = 8) -> ScannedWall {
    ScannedWall(identifier: id, start: a, end: b, heightM: heightFt * ft)
}

/// A room from its corners (in order, feet). Wall identifiers are "<prefix>-w<n>".
func room(_ id: String, _ name: String = "Bedroom", floor: FloorID = .first, frame: String = "session:A",
          prefix: String, corners: [Vec2], heightFt: Double = 8, openings: [ScannedOpening] = []) -> ScannedRoom {
    var walls: [ScannedWall] = []
    for i in corners.indices {
        walls.append(scanWall("\(prefix)-w\(i + 1)", corners[i], corners[(i + 1) % corners.count], heightFt: heightFt))
    }
    return ScannedRoom(roomID: id, name: name, floor: floor, frame: frame, walls: walls, openings: openings,
                       scanFile: PackageFormat.roomScan(id))
}

func opening(_ id: String, _ kind: OpeningKind, wall: String?, centre: Vec2, widthFt: Double, heightFt: Double,
             bottomFt: Double?) -> ScannedOpening {
    ScannedOpening(identifier: id, kind: kind, parentWallIdentifier: wall, centre: centre, widthM: widthFt * ft,
                   heightM: heightFt * ft, bottomAboveFloorM: bottomFt.map { $0 * ft })
}

func emptyPlan() -> FloorplanFile { FloorplanFile(projectNumber: "0000000001", visitID: "V20261218-K7Q2M9XA") }

func makeDraft() -> VisitDraft {
    VisitDraft(visitID: "V20261218-K7Q2M9XA",
               project: ProjectRef(projectNumber: "0000000001", address: "100 Example Street", jobType: .remodel),
               engineer: EngineerRef(engineerID: engineer, name: "Sample Engineer (fictional)"),
               startedAt: "2026-12-18T17:02:00Z",
               device: Manifest.Device(model: "iPad", osVersion: "18.0", appVersion: "0.1.0", appBuild: "1"),
               standinsActive: [], checklist: [], standardListVersion: "0.1-draft",
               fable: .init(status: .standin, schemaVersion: nil), questions: nil)
}

func input(_ rooms: [ScannedRoom], origin: OriginChoice, existing: FloorplanFile = emptyPlan(),
           sources: ScanSourceMap = ScanSourceMap(), frames: [String: Transform2D] = [:],
           floor: FloorID = .first) -> MergeInput {
    MergeInput(buildingID: "B-1", floor: floor, rooms: rooms, referenceFrame: "session:A", frameTransforms: frames,
               origin: origin, existing: existing, sources: sources, engineerID: engineer, recordedAt: at)
}

/// Apply a merge's changes to a draft, as the store would.
func apply(_ r: MergeResult, to d: inout VisitDraft) throws {
    for c in r.changes { try c.apply(to: &d) }
}

extension Record where V == WallValues {
    var pts: [Double] { [values.start.xFt, values.start.yFt, values.end.xFt, values.end.yFt] }
}
