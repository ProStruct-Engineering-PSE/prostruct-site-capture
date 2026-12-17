#if os(iOS)
import CaptureModels
import FloorPlan
import Foundation

/// A pretend room scan for the simulator and UI tests, which have no LiDAR: Debug builds started with `-fakeScan` only.
/// The room is made up. Its walls turn up one by one; one side stays half scanned for the first 12 seconds.
enum FakeScan {
    static var isOn: Bool {
        #if DEBUG
        return ProcessInfo.processInfo.arguments.contains("-fakeScan")
        #else
        return false
        #endif
    }

    /// About 18 x 14 ft with 8 ft ceilings, a door and a window.
    static func room(roomID: String, name: String, floor: FloorID, frame: String, after s: Double) -> ScannedRoom {
        let w = 5.5, d = 4.27, h = 2.44
        let found = max(0, Int(s / 1.4))
        let side = s < 12 ? 1.6 : d
        let all = [
            ScannedWall(identifier: "fake-s", start: Vec2(0, 0), end: Vec2(w, 0), heightM: h),
            ScannedWall(identifier: "fake-e", start: Vec2(w, 0), end: Vec2(w, d), heightM: h),
            ScannedWall(identifier: "fake-n", start: Vec2(w, d), end: Vec2(0, d), heightM: h),
            ScannedWall(identifier: "fake-w", start: Vec2(0, d), end: Vec2(0, d - side), heightM: h),
        ]
        let walls = Array(all.prefix(found))
        let openings = [
            ScannedOpening(identifier: "fake-door", kind: .door, parentWallIdentifier: "fake-s", centre: Vec2(1.2, 0), widthM: 0.9,
                           heightM: 2.03, bottomAboveFloorM: 0),
            ScannedOpening(identifier: "fake-window", kind: .window, parentWallIdentifier: "fake-n", centre: Vec2(2.9, d), widthM: 1.8,
                           heightM: 1.2, bottomAboveFloorM: 0.9),
        ].filter { o in walls.contains { $0.identifier == o.parentWallIdentifier } }
        return ScannedRoom(roomID: roomID, name: name, floor: floor, frame: frame, walls: walls, openings: openings,
                           ceilingHeightM: nil, scanFile: PackageFormat.roomScan(roomID))
    }

    static func phone(after s: Double) -> PhonePose {
        let a = s * 0.45
        return PhonePose(at: Vec2(2.75 + 1.5 * cos(a), 2.1 + 1.0 * sin(a)), heading: a)
    }
}
#endif
