import CaptureModels
import Foundation

/// The visit's scan frames (one per AR session). A value: the app changes it, then journals the whole file with
/// `VisitChange.setScanFrames(registry.file)`, so a crash never loses a frame and replay rebuilds it.
public struct ScanFrameRegistry: Equatable, Sendable {
    public private(set) var file: ScanFramesFile
    /// Reason stored on a frame that was opened but never placed (so a quit visit still seals).
    public static let notPlacedReason = "Not tied to the building during the visit"

    public init(file: ScanFramesFile?, projectNumber: String, visitID: String) {
        self.file = file ?? ScanFramesFile(projectNumber: projectNumber, visitID: visitID, frames: [])
    }

    private func index(_ frameID: String) throws -> Int {
        guard let i = file.frames.firstIndex(where: { $0.id == frameID }) else { throw RegistryError.unknownFrame(frameID) }
        return i
    }

    /// Start a new frame (one AR session). Returns "SF-n": one more than the highest number used, never reused.
    /// The frame starts untied with `notPlacedReason` until `tie` or `markUntied`.
    public mutating func open(kind: ScanFrameKind, label: String, startedAt: String) -> String {
        let n = (file.frames.compactMap { Identifiers.number(in: $0.id) }.max() ?? 0) + 1
        let id = "SF-\(n)"
        file.frames.append(ScanFrameRecord(id: id, label: label, kind: kind, startedAt: startedAt, roomIDs: [],
                                           toBuilding: nil, nullReasons: ["to_building": Self.notPlacedReason]))
        return id
    }

    /// A room scanned in this frame. A room is in one frame only (a redo in another session is refused: the caller
    /// opens the room's own frame instead).
    public mutating func addRoom(_ roomID: String, to frameID: String) throws {
        let i = try index(frameID)
        if let other = file.frames.first(where: { $0.id != frameID && $0.roomIDs.contains(roomID) }) {
            throw RegistryError.roomInOtherFrame(roomID, other.id)
        }
        if !file.frames[i].roomIDs.contains(roomID) { file.frames[i].roomIDs.append(roomID) }
    }

    /// Replace the rooms of a frame (RoomPlanFrames: from the capture state). A room already in another frame is
    /// refused, as in `addRoom`.
    public mutating func setRooms(_ roomIDs: [String], of frameID: String) throws {
        let i = try index(frameID)
        for r in roomIDs {
            if let other = file.frames.first(where: { $0.id != frameID && $0.roomIDs.contains(r) }) {
                throw RegistryError.roomInOtherFrame(r, other.id)
            }
        }
        file.frames[i].roomIDs = roomIDs
    }

    /// Store a tie. Refuses one that tilts or scales (ARKit frames are level), and a world_map tie whose source
    /// frame is unknown.
    public mutating func tie(_ frameID: String, _ tie: FrameTie) throws {
        let i = try index(frameID)
        guard FrameMath.isRigid(tie.transformM, level: true) else { throw RegistryError.notLevel }
        if tie.method == .worldMap, let via = tie.viaFrameID, !file.frames.contains(where: { $0.id == via }) {
            throw RegistryError.unknownFrame(via)
        }
        file.frames[i].toBuilding = tie
        file.frames[i].nullReasons["to_building"] = nil
    }

    /// Keep the frame without a tie, with the engineer's reason (at least 3 characters).
    public mutating func markUntied(_ frameID: String, reason: String) throws {
        let i = try index(frameID)
        let text = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        guard NullReason.isValid(text) else { throw RegistryError.reasonTooShort }
        file.frames[i].toBuilding = nil
        file.frames[i].nullReasons["to_building"] = text
    }

    public func tie(of frameID: String) -> FrameTie? { file.frames.first { $0.id == frameID }?.toBuilding }

    /// Newest tied frame that has a saved world map (the app passes which frames have a map file): the map to start
    /// the next session with, so it can relocalise into a tied frame.
    public func relocalisationCandidate(framesWithMaps: Set<String>) -> String? {
        file.frames.enumerated()
            .filter { $0.element.toBuilding != nil && framesWithMaps.contains($0.element.id) }
            .max { a, b in
                if a.element.startedAt != b.element.startedAt { return a.element.startedAt < b.element.startedAt }
                return a.offset < b.offset
            }?.element.id
    }
}

public enum RegistryError: Error, Equatable, Sendable {
    case unknownFrame(String)
    /// (room, the frame it is already in)
    case roomInOtherFrame(String, String)
    case notLevel
    case reasonTooShort
}
