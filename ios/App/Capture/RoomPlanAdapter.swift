#if os(iOS) && canImport(RoomPlan)
import CaptureModels
import FloorPlan
import Foundation
import RoomPlan
import simd

/// Turns Apple's `CapturedRoom` into FloorPlan's plain `ScannedRoom`. All the geometry maths is in FloorPlan
/// (`ScannedWall(transform:...)`, `ScannedOpening(transform:...)`), tested on Linux; this file only reads RoomPlan's
/// properties. NEEDS DEVICE TEST: real RoomPlan output has not been run through this yet.
enum RoomPlanAdapter {
    static func scannedRoom(_ room: CapturedRoom, roomID: String, name: String, floor: FloorID,
                            frame: String) -> ScannedRoom {
        // Floor level (world Y): the floor surface if RoomPlan found one (iOS 17), else the lowest wall bottom.
        let wallBottoms = room.walls.map { Double($0.transform.columns.3.y) - Double($0.dimensions.y) / 2 }
        let floorY: Double? = room.floors.first.map { Double($0.transform.columns.3.y) } ?? wallBottoms.min()

        let walls = room.walls.compactMap { s in
            ScannedWall(identifier: s.identifier.uuidString, transform: s.transform.columnMajor,
                        widthM: Double(s.dimensions.x), heightM: Double(s.dimensions.y))
        }
        func openings(_ list: [CapturedRoom.Surface], _ kind: OpeningKind) -> [ScannedOpening] {
            list.compactMap { s in
                ScannedOpening(identifier: s.identifier.uuidString, kind: kind,
                               parentWallIdentifier: s.parentIdentifier?.uuidString, transform: s.transform.columnMajor,
                               widthM: Double(s.dimensions.x), heightM: Double(s.dimensions.y), floorLevelM: floorY)
            }
        }
        let all = openings(room.doors, .door) + openings(room.windows, .window) + openings(room.openings, .opening)
        // RoomPlan gives no ceiling surface; the merge uses the tallest wall (ScannedRoom.ceilingHeightM nil).
        return ScannedRoom(roomID: roomID, name: name, floor: floor, frame: frame, walls: walls, openings: all,
                           ceilingHeightM: nil, scanFile: PackageFormat.roomScan(roomID))
    }

    /// Counts shown after a scan.
    static func summary(_ room: CapturedRoom) -> String {
        "\(room.walls.count) walls, \(room.doors.count) doors, \(room.windows.count) windows, "
            + "\(room.openings.count) openings"
    }
}
#endif
