import CaptureModels
import Foundation

// B-01: merge the room scans of one floor into the package's plan records.
//
// Steps: (1) move every room into the reference frame (rooms of one RoomPlan session already share it; other floors
// and sessions come with a transform from FloorAlignment), (2) move the reference frame so the engineer's origin
// corner is (0,0) and the chosen wall runs along +x, (3) join the two faces of a wall shared by two rooms into one
// wall, (4) put each door/window on its wall with its offset from the wall's start, (5) build wall, opening and room
// records in feet, keeping IDs and anything the engineer already entered (wall type, bearing, photos...).
//
// Positions are where RoomPlan put the wall surfaces. A wall seen from both sides is placed midway between its two
// faces (about its centreline); a wall seen from one side stays on that face. NEEDS DEVICE TEST for accuracy (R-01).

/// Which end of a wall.
public enum WallEnd: String, Codable, Sendable { case start, end }

/// Where the building's origin is and which way +x runs. Chosen by the engineer, in the reference frame.
public enum OriginChoice: Codable, Equatable, Sendable {
    /// The corner at one end of a scanned wall; +x runs along that wall, away from the corner.
    case wallEnd(wallIdentifier: String, end: WallEnd)
    /// A point in the reference frame, and a second point that sets the +x direction.
    case points(origin: Vec2, xToward: Vec2)
}

/// How close two scanned faces must be to count as one wall. Defaults suit wood-frame walls (4-7 in thick).
public struct MergeTolerances: Codable, Equatable, Sendable {
    /// Largest distance between the two faces of one wall (about 10 in).
    public var sharedWallMaxGapM: Double
    /// Largest angle between the two faces.
    public var sharedWallMaxAngleDeg: Double
    /// The faces must overlap along their length by at least this part of the shorter one.
    public var sharedWallMinOverlapFraction: Double
    /// A door or window without a parent wall is put on the nearest wall within this distance.
    public var openingToWallMaxDistanceM: Double
    /// Walls shorter than this are dropped as scan noise.
    public var minWallLengthM: Double
    public init(sharedWallMaxGapM: Double = 0.25, sharedWallMaxAngleDeg: Double = 5,
                sharedWallMinOverlapFraction: Double = 0.5, openingToWallMaxDistanceM: Double = 0.3,
                minWallLengthM: Double = 0.1) {
        self.sharedWallMaxGapM = sharedWallMaxGapM; self.sharedWallMaxAngleDeg = sharedWallMaxAngleDeg
        self.sharedWallMinOverlapFraction = sharedWallMinOverlapFraction
        self.openingToWallMaxDistanceM = openingToWallMaxDistanceM; self.minWallLengthM = minWallLengthM
    }
}

/// Which RoomPlan surfaces made each package element, so a re-merge (after a new room or a redo) keeps the same IDs.
/// Not part of the package: the app keeps it next to its scan state.
public struct ScanSourceMap: Codable, Equatable, Sendable {
    /// Wall ID (`W-3`) to RoomPlan wall identifiers.
    public var walls: [String: [String]]
    /// Opening ID (`O-2`) to RoomPlan door/window/opening identifiers.
    public var openings: [String: [String]]
    public init(walls: [String: [String]] = [:], openings: [String: [String]] = [:]) {
        self.walls = walls; self.openings = openings
    }
}

public struct MergeInput: Sendable {
    public var buildingID: String
    public var floor: FloorID
    /// Every scanned room of this floor (all of them: walls of this floor that no room explains are removed).
    public var rooms: [ScannedRoom]
    /// The frame the origin is given in (normally the first floor's first scan session).
    public var referenceFrame: String
    /// For every other frame: the transform into the reference frame (from FloorAlignment). Rooms in a frame with no
    /// transform are left out, with a warning.
    public var frameTransforms: [String: Transform2D]
    public var origin: OriginChoice
    /// The visit's current floor plan (to keep IDs and the engineer's entries).
    public var existing: FloorplanFile
    public var sources: ScanSourceMap
    public var engineerID: String
    public var recordedAt: String
    public init(buildingID: String, floor: FloorID, rooms: [ScannedRoom], referenceFrame: String,
                frameTransforms: [String: Transform2D] = [:], origin: OriginChoice, existing: FloorplanFile,
                sources: ScanSourceMap = ScanSourceMap(), engineerID: String, recordedAt: String) {
        self.buildingID = buildingID; self.floor = floor; self.rooms = rooms; self.referenceFrame = referenceFrame
        self.frameTransforms = frameTransforms; self.origin = origin; self.existing = existing
        self.sources = sources; self.engineerID = engineerID; self.recordedAt = recordedAt
    }
}

public enum MergeWarning: Equatable, Sendable {
    case roomNotAligned(roomID: String, frame: String)
    case wallTooShort(roomID: String, wallIdentifier: String)
    case openingWithoutWall(roomID: String, openingIdentifier: String)
    case openingPastWallEnd(openingID: String, wallID: String)

    public var message: String {
        switch self {
        case .roomNotAligned(let r, _):
            return "\(r) was scanned in another session or floor and isn't aligned yet. Align it with two reference points."
        case .wallTooShort(let r, _): return "A very short wall piece in \(r) was ignored as scan noise."
        case .openingWithoutWall(let r, _): return "A door or window in \(r) isn't on any wall and was left out."
        case .openingPastWallEnd(let o, let w): return "\(o) runs past the end of \(w). Check the scan."
        }
    }
}

public enum MergeError: Error, Equatable, Sendable {
    case noRooms
    case roomOnOtherFloor(roomID: String)
    case originWallNotFound(String)
    case originPointsTooClose
}

public struct MergeResult: Equatable, Sendable {
    public var walls: [Record<WallValues>]
    public var openings: [Record<OpeningValues>]
    public var rooms: [Record<RoomValues>]
    /// Elements of this floor no longer in the scans (openings first, then walls).
    public var removedIDs: [String]
    /// The whole updated map; the app saves it.
    public var sources: ScanSourceMap
    public var warnings: [MergeWarning]
    /// Walls seen from two rooms and joined into one.
    public var sharedWallCount: Int

    /// The changes to send, in a safe order: walls, openings, rooms, then removals.
    public var changes: [VisitChange] {
        walls.map(VisitChange.upsertWall) + openings.map(VisitChange.upsertOpening) + rooms.map(VisitChange.upsertRoom)
            + removedIDs.map { VisitChange.removeElement(id: $0) }
    }
}

public struct FloorPlanMerger: Sendable {
    public var tolerances: MergeTolerances
    public init(tolerances: MergeTolerances = MergeTolerances()) { self.tolerances = tolerances }

    static let defaultWallReasons = [
        "wall_type_id": WallTypes.defaultNoTypeReason,
        "bearing": "Not confirmed on site",
        "height_ft": "Height not found in the scan",
    ]

    /// The transform from the reference frame to the building frame (origin at (0,0), chosen wall along +x).
    public static func originTransform(_ choice: OriginChoice, rooms: [ScannedRoom], referenceFrame: String,
                                       frameTransforms: [String: Transform2D] = [:]) throws -> Transform2D {
        let (o, x): (Vec2, Vec2)
        switch choice {
        case .points(let origin, let xToward):
            (o, x) = (origin, xToward)
        case .wallEnd(let ident, let end):
            var found: (Vec2, Vec2)?
            for r in rooms {
                guard let t = r.frame == referenceFrame ? .identity : frameTransforms[r.frame],
                      let w = r.walls.first(where: { $0.identifier == ident }) else { continue }
                let s = t.apply(w.start), e = t.apply(w.end)
                found = end == .start ? (s, e) : (e, s)
                break
            }
            guard let f = found else { throw MergeError.originWallNotFound(ident) }
            (o, x) = f
        }
        guard o.distance(to: x) >= 0.1 else { throw MergeError.originPointsTooClose }
        return Transform2D.placing(origin: o, xToward: x)
    }

    public func merge(_ input: MergeInput) throws -> MergeResult {
        guard !input.rooms.isEmpty else { throw MergeError.noRooms }
        if let r = input.rooms.first(where: { $0.floor != input.floor }) { throw MergeError.roomOnOtherFloor(roomID: r.roomID) }
        let toBuilding = try Self.originTransform(input.origin, rooms: input.rooms, referenceFrame: input.referenceFrame,
                                                  frameTransforms: input.frameTransforms)
        var warnings: [MergeWarning] = []

        // 1-2. Rooms into the building frame (metres).
        let rooms = input.rooms.sorted { idOrder($0.roomID, $1.roomID) }
        var placed: [(room: ScannedRoom, t: Transform2D)] = []
        for r in rooms {
            guard let t = r.frame == input.referenceFrame ? .identity : input.frameTransforms[r.frame] else {
                warnings.append(.roomNotAligned(roomID: r.roomID, frame: r.frame)); continue
            }
            placed.append((r, t.then(toBuilding)))
        }
        var pieces: [Piece] = []
        for (r, t) in placed {
            for w in r.walls {
                let seg = Segment(t.apply(w.start), t.apply(w.end))
                if seg.length < tolerances.minWallLengthM {
                    warnings.append(.wallTooShort(roomID: r.roomID, wallIdentifier: w.identifier)); continue
                }
                pieces.append(Piece(roomID: r.roomID, identifier: w.identifier, seg: seg, heightM: w.heightM))
            }
        }

        // 3. Join faces of shared walls (union-find over pieces from different rooms).
        var parent = Array(pieces.indices)
        func find(_ i: Int) -> Int { var i = i; while parent[i] != i { parent[i] = parent[parent[i]]; i = parent[i] }; return i }
        for i in pieces.indices {
            for j in pieces.indices where j > i && pieces[i].roomID != pieces[j].roomID {
                if sameWall(pieces[i].seg, pieces[j].seg) {
                    let a = find(i), b = find(j)
                    if a != b { parent[max(a, b)] = min(a, b) }
                }
            }
        }
        var clusterOf: [Int] = []
        var clusters: [Cluster] = []
        var rootToCluster: [Int: Int] = [:]
        for i in pieces.indices {
            let root = find(i)
            if let c = rootToCluster[root] { clusters[c].pieces.append(i); clusterOf.append(c) } else {
                rootToCluster[root] = clusters.count; clusterOf.append(clusters.count)
                clusters.append(Cluster(pieces: [i]))
            }
        }
        for c in clusters.indices { clusters[c].fit(pieces) }

        // 5a. Wall IDs: first the walls made from the same RoomPlan surfaces as before, then an existing wall in the
        // same place (a redo of a room gives new surface identifiers), else a new ID.
        let floorWalls = input.existing.walls.filter {
            $0.values.buildingID == input.buildingID && $0.values.floorID == input.floor
        }
        var usedIDs = Set(input.existing.walls.map(\.id))
        var taken = Set<String>()
        var sources = input.sources
        var assigned = [String?](repeating: nil, count: clusters.count)
        let clusterIdents = clusters.map { c in Set(c.pieces.map { pieces[$0].identifier }) }
        for ci in clusters.indices {
            if let w = floorWalls.first(where: { w in
                !taken.contains(w.id) && !clusterIdents[ci].isDisjoint(with: sources.walls[w.id] ?? [])
            }) { assigned[ci] = w.id; taken.insert(w.id) }
        }
        for ci in clusters.indices where assigned[ci] == nil {
            var best: (String, Double)?
            for w in floorWalls where !taken.contains(w.id) {
                let s = Segment(metres(w.values.start), metres(w.values.end))
                if sameWall(s, clusters[ci].segment) {
                    let ov = overlap(s, clusters[ci].segment)
                    if best == nil || ov > best!.1 { best = (w.id, ov) }
                }
            }
            if let b = best { assigned[ci] = b.0; taken.insert(b.0) }
        }
        var wallIDs: [String] = []
        for ci in clusters.indices {
            let wid = assigned[ci] ?? Identifiers.next(prefix: .wall, existing: Array(usedIDs))
            usedIDs.insert(wid); taken.insert(wid); wallIDs.append(wid)
            sources.walls[wid] = clusterIdents[ci].sorted()
        }

        // 5b. Wall records.
        let existingByID = Dictionary(input.existing.walls.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var walls: [Record<WallValues>] = []
        for (ci, c) in clusters.enumerated() {
            let id = wallIDs[ci]
            let start = feetPoint(c.segment.start), end = feetPoint(c.segment.end)
            let height = PlanMath.storeFeet(metres: c.heightM)
            let shared = Set(c.pieces.map { pieces[$0].roomID }).count > 1
            if var w = existingByID[id] {
                w.values.start = start; w.values.end = end
                if keepEngineerValue(w.evidence, "height_ft") == false { w.values.heightFt = height }
                if shared { w.values.side = .interior }
                w.evidence.method = .scan
                w.evidence.recordedBy = input.engineerID; w.evidence.recordedAt = input.recordedAt
                EvidenceRules.reconcile(&w, defaults: Self.defaultWallReasons)
                walls.append(w)
            } else {
                let side = shared ? WallSide.interior : sideOfSingleFaceWall(c, pieces: pieces)
                var w = Record(id: id,
                               values: WallValues(buildingID: input.buildingID, floorID: input.floor, start: start,
                                                  end: end, wallTypeID: nil, thicknessIn: nil, heightFt: height,
                                                  side: side),
                               evidence: Evidence(method: .scan, recordedBy: input.engineerID,
                                                  recordedAt: input.recordedAt,
                                                  note: shared ? nil : side == .exterior
                                                    ? "Side from the scan: no scanned room on the other side. Check."
                                                    : nil))
                EvidenceRules.reconcile(&w, defaults: Self.defaultWallReasons)
                walls.append(w)
            }
        }
        walls = WallTypes.apply(input.existing.wallTypes, to: walls)

        // 4. Openings onto walls.
        var openingPieces: [OpeningPiece] = []
        for (r, t) in placed {
            let roomPieces = pieces.indices.filter { pieces[$0].roomID == r.roomID }
            for o in r.openings {
                let centre = t.apply(o.centre)
                var cluster: Int?
                if let p = o.parentWallIdentifier,
                   let pi = roomPieces.first(where: { pieces[$0].identifier == p }) ?? pieces.indices
                    .first(where: { pieces[$0].identifier == p }) {
                    cluster = clusterOf[pi]
                } else {
                    let candidates = roomPieces + pieces.indices.filter { pieces[$0].roomID != r.roomID }
                    var best: (Int, Double)?
                    for pi in candidates {
                        let d = pieces[pi].seg.distance(to: centre)
                        if d <= tolerances.openingToWallMaxDistanceM && (best == nil || d < best!.1) { best = (pi, d) }
                    }
                    cluster = best.map { clusterOf[$0.0] }
                }
                guard let c = cluster else {
                    warnings.append(.openingWithoutWall(roomID: r.roomID, openingIdentifier: o.identifier)); continue
                }
                openingPieces.append(OpeningPiece(roomID: r.roomID, identifier: o.identifier, kind: o.kind, cluster: c,
                                                  along: clusters[c].segment.along(centre), widthM: o.widthM,
                                                  heightM: o.heightM, bottomM: o.bottomAboveFloorM))
            }
        }
        // The same door seen from both rooms: one opening.
        var openingGroups: [[Int]] = []
        for i in openingPieces.indices {
            let a = openingPieces[i]
            if let g = openingGroups.firstIndex(where: { group in
                group.allSatisfy { openingPieces[$0].roomID != a.roomID } && group.contains { j in
                    let b = openingPieces[j]
                    return b.cluster == a.cluster && kindsMatch(a.kind, b.kind)
                        && abs(b.along - a.along) < max(a.widthM, b.widthM) / 2
                }
            }) {
                openingGroups[g].append(i)
            } else {
                openingGroups.append([i])
            }
        }

        let existingOpenings = input.existing.openings
        let floorWallIDs = Set(floorWalls.map(\.id)).union(wallIDs)
        let floorOpenings = existingOpenings.filter { floorWallIDs.contains($0.values.wallID) }
        let openingByID = Dictionary(existingOpenings.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var usedOpeningIDs = Set(existingOpenings.map(\.id))
        var takenOpenings = Set<String>()
        // Merged values per group, then IDs (same surfaces, then same place, then new), then records.
        struct MergedOpening {
            var cluster: Int, wallID: String, along: Double, width: Double, height: Double, kind: OpeningKind
            var bottoms: [Double], idents: Set<String>
        }
        let merged: [MergedOpening] = openingGroups.map { g in
            let ps = g.map { openingPieces[$0] }
            let n = Double(ps.count)
            return MergedOpening(cluster: ps[0].cluster, wallID: wallIDs[ps[0].cluster],
                                 along: ps.map(\.along).reduce(0, +) / n, width: ps.map(\.widthM).reduce(0, +) / n,
                                 height: ps.map(\.heightM).reduce(0, +) / n,
                                 kind: ps.map(\.kind).first { $0 != .opening } ?? .opening,
                                 bottoms: ps.compactMap(\.bottomM), idents: Set(ps.map(\.identifier)))
        }
        var openingIDs = [String?](repeating: nil, count: merged.count)
        for (i, m) in merged.enumerated() {
            if let o = floorOpenings.first(where: { o in
                !takenOpenings.contains(o.id) && !m.idents.isDisjoint(with: sources.openings[o.id] ?? [])
            }) { openingIDs[i] = o.id; takenOpenings.insert(o.id) }
        }
        for (i, m) in merged.enumerated() where openingIDs[i] == nil {
            if let o = floorOpenings.first(where: { o in
                guard !takenOpenings.contains(o.id), o.values.wallID == m.wallID, o.values.kind == m.kind,
                      let off = o.values.offsetFt, let w = o.values.widthFt else { return false }
                return abs(off + w / 2 - WorldTransform.feet(fromMetres: m.along))
                    < WorldTransform.feet(fromMetres: m.width) / 2
            }) { openingIDs[i] = o.id; takenOpenings.insert(o.id) }
        }

        var openings: [Record<OpeningValues>] = []
        for (i, m) in merged.enumerated() {
            let oid = openingIDs[i] ?? Identifiers.next(prefix: .opening, existing: Array(usedOpeningIDs))
            usedOpeningIDs.insert(oid); takenOpenings.insert(oid)
            sources.openings[oid] = m.idents.sorted()
            let wallLen = clusters[m.cluster].segment.length
            var offset = m.along - m.width / 2
            if offset < 0 && offset > -0.03 { offset = 0 }
            if offset < -0.03 || offset + m.width > wallLen + 0.03 {
                warnings.append(.openingPastWallEnd(openingID: oid, wallID: m.wallID))
            }
            let sill: Double? = m.kind == .door ? 0 : m.bottoms.isEmpty ? nil
                : PlanMath.storeFeet(metres: m.bottoms.reduce(0, +) / Double(m.bottoms.count))
            let scanned = OpeningValues(kind: m.kind, wallID: m.wallID, offsetFt: PlanMath.storeFeet(metres: offset),
                                        widthFt: PlanMath.storeFeet(metres: m.width),
                                        heightFt: PlanMath.storeFeet(metres: m.height), sillHeightFt: sill)
            var r: Record<OpeningValues>
            if let ex = openingByID[oid] {
                r = ex
                r.values.kind = m.kind; r.values.wallID = m.wallID
                if !keepEngineerValue(ex.evidence, "offset_ft") { r.values.offsetFt = scanned.offsetFt }
                if !keepEngineerValue(ex.evidence, "width_ft") { r.values.widthFt = scanned.widthFt }
                if !keepEngineerValue(ex.evidence, "height_ft") { r.values.heightFt = scanned.heightFt }
                if !keepEngineerValue(ex.evidence, "sill_height_ft") || m.kind == .door { r.values.sillHeightFt = sill }
                r.evidence.method = .scan
                r.evidence.recordedBy = input.engineerID; r.evidence.recordedAt = input.recordedAt
            } else {
                r = Record(id: oid, values: scanned,
                           evidence: Evidence(method: .scan, recordedBy: input.engineerID, recordedAt: input.recordedAt))
            }
            EvidenceRules.reconcile(&r, defaults: ["sill_height_ft": "Floor level not found in the scan"])
            openings.append(r)
        }

        // 5c. Rooms.
        let roomByID = Dictionary(input.existing.rooms.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var roomRecords: [Record<RoomValues>] = []
        for (r, _) in placed {
            var ids: [String] = []
            for (pi, p) in pieces.enumerated() where p.roomID == r.roomID {
                let id = wallIDs[clusterOf[pi]]
                if !ids.contains(id) { ids.append(id) }
            }
            let heights = r.walls.map(\.heightM).filter { $0 > 0 }
            let ceilingM = r.ceilingHeightM ?? heights.max()
            let ceiling = ceilingM.map { PlanMath.storeFeet(metres: $0) }
            var rec: Record<RoomValues>
            if var ex = roomByID[r.roomID] {
                ex.values.name = r.name; ex.values.floorID = r.floor; ex.values.scanFile = r.scanFile
                ex.values.wallIDs = ids
                if !keepEngineerValue(ex.evidence, "ceiling_height_ft") { ex.values.ceilingHeightFt = ceiling }
                ex.evidence.method = .scan
                ex.evidence.recordedBy = input.engineerID; ex.evidence.recordedAt = input.recordedAt
                rec = ex
            } else {
                rec = Record(id: r.roomID,
                             values: RoomValues(name: r.name, floorID: r.floor, scanFile: r.scanFile, wallIDs: ids,
                                                ceilingHeightFt: ceiling),
                             evidence: Evidence(method: .scan, recordedBy: input.engineerID,
                                                recordedAt: input.recordedAt))
            }
            EvidenceRules.reconcile(&rec, defaults: ["ceiling_height_ft": "Ceiling height not found in the scan"])
            if rec.nullValueFields().count == RoomValues.valueFields.count { rec.evidence.method = nil }
            roomRecords.append(rec)
        }

        // Removals: scanned elements of this floor that no scan explains any more.
        let keptWalls = Set(wallIDs)
        let removedWalls = floorWalls.filter { $0.evidence.method == .scan && !keptWalls.contains($0.id) }.map(\.id)
        let removedOpenings = floorOpenings.filter { $0.evidence.method == .scan && !takenOpenings.contains($0.id) }
            .map(\.id)
        for id in removedWalls { sources.walls[id] = nil }
        for id in removedOpenings { sources.openings[id] = nil }

        let result = MergeResult(walls: walls, openings: openings, rooms: roomRecords,
                                 removedIDs: removedOpenings + removedWalls, sources: sources, warnings: warnings,
                                 sharedWallCount: clusters.filter { c in
                                     Set(c.pieces.map { pieces[$0].roomID }).count > 1 }.count)
        CaptureEvents.record(.captureFloorplanMerged, [
            "floor_id": input.floor.rawValue, "rooms": "\(roomRecords.count)", "walls": "\(walls.count)",
            "openings": "\(openings.count)", "shared_walls": "\(result.sharedWallCount)",
            "removed": "\(result.removedIDs.count)", "warnings": "\(warnings.count)",
        ])
        return result
    }

    // MARK: pieces

    struct Piece {
        var roomID: String
        var identifier: String
        var seg: Segment
        var heightM: Double
    }

    struct OpeningPiece {
        var roomID: String
        var identifier: String
        var kind: OpeningKind
        var cluster: Int
        var along: Double
        var widthM: Double
        var heightM: Double
        var bottomM: Double?
    }

    /// One wall made of one or more scanned faces.
    struct Cluster {
        var pieces: [Int]
        var segment = Segment(.zero, .zero)
        var heightM = 0.0

        mutating func fit(_ all: [Piece]) {
            let ps = pieces.map { all[$0] }
            // Direction of the longest face (first wins on a tie); other faces flipped to agree.
            let longest = ps.enumerated().max { a, b in a.element.seg.length < b.element.seg.length }!.element
            var dir = Vec2.zero
            for p in ps {
                let d = p.seg.vector
                dir = dir + (d.dot(longest.seg.vector) >= 0 ? d : -d)
            }
            dir = dir.normalized
            let n = dir.perpendicular
            // Line offset: average per room (each room is one face), then across rooms: midway between faces.
            var perRoom: [String: (sum: Double, len: Double)] = [:]
            var order: [String] = []
            for p in ps {
                let off = n.dot(p.seg.midpoint)
                if perRoom[p.roomID] == nil { order.append(p.roomID) }
                let cur = perRoom[p.roomID] ?? (0, 0)
                perRoom[p.roomID] = (cur.sum + off * p.seg.length, cur.len + p.seg.length)
            }
            let offset = order.map { perRoom[$0]!.sum / perRoom[$0]!.len }.reduce(0, +) / Double(order.count)
            let ts = ps.flatMap { [dir.dot($0.seg.start), dir.dot($0.seg.end)] }
            let base = n * offset
            segment = Segment(base + dir * ts.min()!, base + dir * ts.max()!)
            heightM = ps.map(\.heightM).max() ?? 0
        }
    }

    // MARK: geometry tests

    /// Two faces are one wall when nearly parallel, close and overlapping along their length.
    func sameWall(_ a: Segment, _ b: Segment) -> Bool {
        guard PlanMath.lineAngleDegrees(a.vector, b.vector) <= tolerances.sharedWallMaxAngleDeg else { return false }
        let gap = max(a.lineDistance(b.midpoint), b.lineDistance(a.midpoint))
        guard gap <= tolerances.sharedWallMaxGapM else { return false }
        return overlap(a, b) >= tolerances.sharedWallMinOverlapFraction * min(a.length, b.length) - 1e-9
    }

    func overlap(_ a: Segment, _ b: Segment) -> Double {
        let t0 = a.along(b.start), t1 = a.along(b.end)
        return max(0, min(a.length, max(t0, t1)) - max(0, min(t0, t1)))
    }

    /// A wall seen from one room: interior if another scanned room is right behind it, else exterior.
    func sideOfSingleFaceWall(_ c: Cluster, pieces: [Piece]) -> WallSide {
        let p = pieces[c.pieces[0]]
        let own = pieces.filter { $0.roomID == p.roomID }.map(\.seg)
        let n = c.segment.direction.perpendicular
        let m = c.segment.midpoint
        let probe = 0.4
        let a = m + n * probe, b = m - n * probe
        let outward = PlanMath.isInside(a, walls: own) ? b : a
        let otherRooms = Set(pieces.map(\.roomID)).subtracting([p.roomID])
        for r in otherRooms where PlanMath.isInside(outward, walls: pieces.filter { $0.roomID == r }.map(\.seg)) {
            return .interior
        }
        return .exterior
    }

    func kindsMatch(_ a: OpeningKind, _ b: OpeningKind) -> Bool { a == b || a == .opening || b == .opening }

    /// True when the engineer recorded this field another way (e.g. taped): a re-scan must not overwrite it.
    func keepEngineerValue(_ e: Evidence, _ field: String) -> Bool {
        if let m = e.methodByField[field] { return m != .scan }
        return false
    }

    func feetPoint(_ p: Vec2) -> PlanPoint {
        PlanPoint(xFt: PlanMath.storeFeet(metres: p.x), yFt: PlanMath.storeFeet(metres: p.y))
    }

    func metres(_ p: PlanPoint) -> Vec2 {
        Vec2(WorldTransform.metres(fromFeet: p.xFt), WorldTransform.metres(fromFeet: p.yFt))
    }
}

/// Orders IDs like R-2 before R-10.
func idOrder(_ a: String, _ b: String) -> Bool {
    let na = Identifiers.number(in: a), nb = Identifiers.number(in: b)
    if let x = na, let y = nb, x != y { return x < y }
    return a < b
}
