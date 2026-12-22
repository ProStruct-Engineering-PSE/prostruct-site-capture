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
//
// Sides (A2, first device test): each scanned face knows which side its room is on (the inside of the room's own wall
// loop). Only faces seen from OPPOSITE sides make a shared, interior wall. Faces seen from the SAME side (two scans of
// one open space) are the same face: they become one wall on that face, and its side follows the one-face rule.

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
    /// A2: an open space in several scans. Scan room ID -> the room record it is folded into.
    public var partOf: [String: String]
    /// A3: the engineer's answers to gaps (for the room note).
    public var gapDecisions: [String: GapDecision]
    /// A3: keep/remove answers for possible furniture. A removed surface is left out of the merge.
    public var stubDecisions: [String: StubDecision]
    /// A5: walls whose side the engineer set. Never changed by the merge.
    public var engineerSides: [String: WallSide]
    public init(buildingID: String, floor: FloorID, rooms: [ScannedRoom], referenceFrame: String,
                frameTransforms: [String: Transform2D] = [:], origin: OriginChoice, existing: FloorplanFile,
                sources: ScanSourceMap = ScanSourceMap(), engineerID: String, recordedAt: String,
                partOf: [String: String] = [:], gapDecisions: [String: GapDecision] = [:],
                stubDecisions: [String: StubDecision] = [:], engineerSides: [String: WallSide] = [:]) {
        self.buildingID = buildingID; self.floor = floor; self.rooms = rooms; self.referenceFrame = referenceFrame
        self.frameTransforms = frameTransforms; self.origin = origin; self.existing = existing
        self.sources = sources; self.engineerID = engineerID; self.recordedAt = recordedAt
        self.partOf = partOf; self.gapDecisions = gapDecisions; self.stubDecisions = stubDecisions
        self.engineerSides = engineerSides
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
    case wallNotFound(String)
    case roomNotFound(String)
    /// The building record (origin words) isn't set up yet.
    case noBuildingSetup(String)
    /// The x turn must be 0, 90, 180 or 270 degrees.
    case badXTurn(Int)
    /// A taped length must be more than 0 and a reason at least 3 letters.
    case badGapAnswer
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
    /// Walls seen from two rooms (from opposite sides) and joined into one.
    public var sharedWallCount: Int
    /// A2: walls whose face was seen by more than one scan from the same side (one open space scanned twice).
    public var sameFaceWallCount: Int = 0
    /// D-PG-9: where each merged wall's line is (centreline or one face), by wall ID.
    public var wallLines: [String: WallLineInfo] = [:]

    /// The changes to send, in a safe order: walls, openings, rooms, then removals.
    public var changes: [VisitChange] {
        walls.map(VisitChange.upsertWall)
            + walls.compactMap { w in wallLines[w.id].map { VisitChange.setWallLine(wallID: w.id, $0) } }
            + openings.map(VisitChange.upsertOpening) + rooms.map(VisitChange.upsertRoom)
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

    public func merge(_ input: MergeInput, sink: CaptureEventSink? = nil) throws -> MergeResult {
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
        let removedSurfaces = Set(input.stubDecisions.filter { $0.value == .remove }.keys)
        var pieces: [Piece] = []
        var loops: [String: [Segment]] = [:]
        for (r, t) in placed {
            var segs: [(ScannedWall, Segment)] = []
            for w in r.walls where !removedSurfaces.contains(w.identifier) {
                let seg = Segment(t.apply(w.start), t.apply(w.end))
                if seg.length < tolerances.minWallLengthM {
                    warnings.append(.wallTooShort(roomID: r.roomID, wallIdentifier: w.identifier)); continue
                }
                segs.append((w, seg))
            }
            // Which side of each face is inside this scan's room (its own wall loop, gaps closed for the test).
            let loop = Outline.closed(segs.map(\.1), tolerance: RoomOverlap.outlineToleranceM)
            loops[r.roomID] = loop
            for (i, (w, seg)) in segs.enumerated() {
                pieces.append(Piece(roomID: r.roomID, recordID: input.partOf[r.roomID] ?? r.roomID,
                                    identifier: w.identifier, seg: seg, heightM: w.heightM,
                                    inward: Outline.inward(i, of: segs.map(\.1), closedLoop: loop, probe: 0.15)))
            }
        }

        // 3. Join faces of one wall seen from different scans (union-find): from opposite sides they are the two faces
        // of a shared wall, from the same side they are one face scanned twice.
        var parent = Array(pieces.indices)
        func find(_ i: Int) -> Int { var i = i; while parent[i] != i { parent[i] = parent[parent[i]]; i = parent[i] }; return i }
        for i in pieces.indices {
            for j in pieces.indices where j > i && pieces[i].roomID != pieces[j].roomID {
                if sameWall(pieces[i].seg, pieces[j].seg, sameSide: pieces[i].inward.dot(pieces[j].inward) > 0) {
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
        var overlapCache: [String: Double] = [:]
        func floorsOverlap(_ a: String, _ b: String) -> Bool {
            // Rooms (records) covering the same floor: their scans overlap a lot.
            let key = RoomOverlap.pairKey(a, b)
            if let v = overlapCache[key] { return v >= RoomOverlap.askFraction }
            var best = 0.0
            for (ra, la) in loops where (input.partOf[ra] ?? ra) == a {
                for (rb, lb) in loops where (input.partOf[rb] ?? rb) == b {
                    best = max(best, Outline.overlapFraction(la, lb, step: RoomOverlap.sampleStepM))
                }
            }
            overlapCache[key] = best
            return best >= RoomOverlap.askFraction
        }
        var walls: [Record<WallValues>] = []
        var wallLines: [String: WallLineInfo] = [:]
        var notesUpdated: [String] = []
        for (ci, c) in clusters.enumerated() {
            let id = wallIDs[ci]
            let start = feetPoint(c.segment.start), end = feetPoint(c.segment.end)
            let height = PlanMath.storeFeet(metres: c.heightM)
            let shared = c.isShared
            let engineerSide = input.engineerSides[id]
            let scanSide = shared ? WallSide.interior
                : sideOfSingleFaceWall(c, pieces: pieces, loops: loops, partOf: input.partOf, sameFloor: floorsOverlap)
            let side = engineerSide ?? scanSide
            // The automatic note follows the side; none when the engineer set the side.
            let autoNote = engineerSide == nil && side == .exterior ? AutoNotes.exteriorFromScan : nil
            // D-PG-9: where the stored line is. Both sides seen: the centreline. One side seen: that face, and the
            // room it was seen from is on that side of the line (plus = left of start->end, seen from above).
            wallLines[id] = WallLineInfo(c.wallLine.line, faceSide: c.wallLine.face)
            if var w = existingByID[id] {
                w.values.start = start; w.values.end = end
                if keepEngineerValue(w.evidence, "height_ft") == false { w.values.heightFt = height }
                w.values.side = side
                if AutoNotes.isAutomaticWallNote(w.evidence.note) && w.evidence.note != autoNote {
                    w.evidence.note = autoNote
                    notesUpdated.append(id)
                }
                w.evidence.method = .scan
                w.evidence.recordedBy = input.engineerID; w.evidence.recordedAt = input.recordedAt
                EvidenceRules.reconcile(&w, defaults: Self.defaultWallReasons)
                walls.append(w)
            } else {
                var w = Record(id: id,
                               values: WallValues(buildingID: input.buildingID, floorID: input.floor, start: start,
                                                  end: end, wallTypeID: nil, thicknessIn: nil, heightFt: height,
                                                  side: side),
                               evidence: Evidence(method: .scan, recordedBy: input.engineerID,
                                                  recordedAt: input.recordedAt, note: autoNote))
                EvidenceRules.reconcile(&w, defaults: Self.defaultWallReasons)
                walls.append(w)
            }
        }
        for id in notesUpdated {
            CaptureEvents.record(.captureWallNoteUpdated, [
                "wall_id": id, "side": walls.first { $0.id == id }?.values.side.rawValue ?? "",
            ], to: sink)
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

        // 5c. Rooms: one record per room; an open space's other scans are folded into its main room (A2).
        let roomByID = Dictionary(input.existing.rooms.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var groups: [(record: String, scans: [ScannedRoom])] = []
        for (r, _) in placed {
            let rid = input.partOf[r.roomID] ?? r.roomID
            if let g = groups.firstIndex(where: { $0.record == rid }) { groups[g].scans.append(r) } else {
                groups.append((rid, [r]))
            }
        }
        // The main room's own scan first, then its parts in ID order.
        groups = groups.map { g in
            (g.record, g.scans.sorted { a, b in
                a.roomID == g.record ? true : b.roomID == g.record ? false : idOrder(a.roomID, b.roomID) })
        }.sorted { idOrder($0.record, $1.record) }
        let wallByID = Dictionary(walls.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let surfaceWall = Dictionary(sources.walls.flatMap { wid, idents in idents.map { ($0, wid) } },
                                     uniquingKeysWith: { a, _ in a })
        var furniture: [PossibleFurniture] = []
        for (r, _) in placed {
            let h = StubCheck.roomHeightM(r)
            for w in StubCheck.pieces(in: r) where !removedSurfaces.contains(w.identifier) {
                furniture.append(PossibleFurniture(surfaceIdentifier: w.identifier,
                                                   roomID: input.partOf[r.roomID] ?? r.roomID,
                                                   wallID: surfaceWall[w.identifier],
                                                   lengthFt: PlanMath.storeFeet(metres: w.segment.length),
                                                   heightFt: PlanMath.storeFeet(metres: w.heightM),
                                                   roomHeightFt: PlanMath.storeFeet(metres: h)))
            }
        }
        // Walls made only of possible furniture stay out of the outline (RoomGaps.furnitureWalls).
        let stubSurfaces = Set(furniture.map(\.surfaceIdentifier))
        let stubWalls = Set(clusterIdents.indices.filter { ci in
            clusterIdents[ci].allSatisfy { stubSurfaces.contains($0) } }.map { wallIDs[$0] })
        var roomRecords: [Record<RoomValues>] = []
        var gapsFound: [(String, Int, Int)] = []
        for (recordID, scans) in groups {
            let r = scans[0]
            var ids: [String] = []
            for (pi, p) in pieces.enumerated() where p.recordID == recordID {
                let id = wallIDs[clusterOf[pi]]
                if !ids.contains(id) { ids.append(id) }
            }
            let heights = scans.flatMap(\.walls).map(\.heightM).filter { $0 > 0 }
            let ceilingM = r.ceilingHeightM ?? scans.compactMap(\.ceilingHeightM).max() ?? heights.max()
            let ceiling = ceilingM.map { PlanMath.storeFeet(metres: $0) }
            let name = RoomGaps.combinedName(scans.map(\.name))
            var rec: Record<RoomValues>
            if var ex = roomByID[recordID] {
                ex.values.name = name; ex.values.floorID = r.floor; ex.values.scanFile = r.scanFile
                ex.values.wallIDs = ids
                if !keepEngineerValue(ex.evidence, "ceiling_height_ft") { ex.values.ceilingHeightFt = ceiling }
                ex.evidence.method = .scan
                ex.evidence.recordedBy = input.engineerID; ex.evidence.recordedAt = input.recordedAt
                rec = ex
            } else {
                rec = Record(id: recordID,
                             values: RoomValues(name: name, floorID: r.floor, scanFile: r.scanFile, wallIDs: ids,
                                                ceilingHeightFt: ceiling),
                             evidence: Evidence(method: .scan, recordedBy: input.engineerID,
                                                recordedAt: input.recordedAt))
            }
            EvidenceRules.reconcile(&rec, defaults: ["ceiling_height_ft": "Ceiling height not found in the scan"])
            if rec.nullValueFields().count == RoomValues.valueFields.count { rec.evidence.method = nil }
            // A3: gaps in the outline, open-space parts and possible furniture, in the note's automatic part (the
            // engineer's own text before it is kept). Recomputed on every merge.
            let gaps = RoomGaps.gaps(of: rec, walls: wallByID, excluding: stubWalls)
            let sentences = RoomGaps.noteSentences(roomID: recordID, gaps: gaps, decisions: input.gapDecisions,
                                                   furniture: furniture, stubDecisions: input.stubDecisions,
                                                   parts: scans.map { ($0.roomID, $0.name) })
            rec.evidence.note = AutoNotes.compose(engineer: rec.evidence.note, automatic: sentences)
            let open = gaps.filter { !(input.gapDecisions[$0.key]?.resolves ?? false) }.count
            if !gaps.isEmpty { gapsFound.append((recordID, gaps.count, open)) }
            roomRecords.append(rec)
        }

        // Removals: scanned elements of this floor that no scan explains any more.
        let keptWalls = Set(wallIDs)
        let removedWalls = floorWalls.filter { $0.evidence.method == .scan && !keptWalls.contains($0.id) }.map(\.id)
        let removedOpenings = floorOpenings.filter { $0.evidence.method == .scan && !takenOpenings.contains($0.id) }
            .map(\.id)
        for id in removedWalls { sources.walls[id] = nil }
        for id in removedOpenings { sources.openings[id] = nil }
        // Room records of an open space's other scans: folded into the main room (A2).
        let keptRooms = Set(roomRecords.map(\.id))
        let removedRooms = input.existing.rooms.filter { r in
            r.values.floorID == input.floor && input.partOf[r.id] != nil && !keptRooms.contains(r.id)
        }.map(\.id)

        let result = MergeResult(walls: walls, openings: openings, rooms: roomRecords,
                                 removedIDs: removedRooms + removedOpenings + removedWalls, sources: sources,
                                 warnings: warnings, sharedWallCount: clusters.filter(\.isShared).count,
                                 sameFaceWallCount: clusters.filter { $0.hasSameFace }.count, wallLines: wallLines)
        if result.sameFaceWallCount > 0 {
            CaptureEvents.record(.captureWallSameFaceJoined, [
                "floor_id": input.floor.rawValue, "walls": "\(result.sameFaceWallCount)",
            ], to: sink)
        }
        for (roomID, count, open) in gapsFound {
            CaptureEvents.record(.captureOutlineGapFound, [
                "room_id": roomID, "gaps": "\(count)", "unresolved": "\(open)",
            ], to: sink)
        }
        let openFurniture = furniture.filter { input.stubDecisions[$0.surfaceIdentifier] == nil }
        for roomID in Set(openFurniture.map(\.roomID)).sorted(by: idOrder) {
            CaptureEvents.record(.capturePossibleFurnitureFound, [
                "room_id": roomID, "pieces": "\(openFurniture.filter { $0.roomID == roomID }.count)",
            ], to: sink)
        }
        CaptureEvents.record(.captureFloorplanMerged, [
            "floor_id": input.floor.rawValue, "rooms": "\(roomRecords.count)", "walls": "\(walls.count)",
            "openings": "\(openings.count)", "shared_walls": "\(result.sharedWallCount)",
            "removed": "\(result.removedIDs.count)", "warnings": "\(warnings.count)",
        ], to: sink)
        return result
    }

    // MARK: pieces

    struct Piece {
        /// The scan it came from.
        var roomID: String
        /// The room record it belongs to (an open space's main room for its other scans).
        var recordID: String
        var identifier: String
        var seg: Segment
        var heightM: Double
        /// Unit vector from the face into its room.
        var inward: Vec2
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
        /// Faces seen from the left (+) and from the right (-) of `segment`'s direction.
        var sideCounts = (plus: 0, minus: 0)
        /// Scans per side, to tell one face scanned twice.
        var scansPerSide = (plus: 0, minus: 0)
        /// Seen from both sides: a shared wall between two rooms, interior.
        var isShared: Bool { sideCounts.plus > 0 && sideCounts.minus > 0 }
        /// One side seen by more than one scan (an open space scanned twice).
        var hasSameFace: Bool { scansPerSide.plus > 1 || scansPerSide.minus > 1 }
        /// D-PG-9: the stored line is the centreline when both sides were seen, else the one face that was seen:
        /// the left face of `segment` (start to end, seen from above) when its room is on the left (plus) side.
        var wallLine: (line: WallLine, face: FaceSide?) {
            if isShared { return (.centreline, nil) }
            return (.face, sideCounts.plus > 0 ? .left : .right)
        }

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
            // Line offset: each side is one face (average of the faces seen from that side, by length); with both
            // sides seen, midway between the two faces (about the centreline).
            var plus = (sum: 0.0, len: 0.0), minus = (sum: 0.0, len: 0.0)
            var plusScans = Set<String>(), minusScans = Set<String>()
            for p in ps {
                let off = n.dot(p.seg.midpoint)
                if p.inward.dot(n) >= 0 {
                    plus = (plus.sum + off * p.seg.length, plus.len + p.seg.length); plusScans.insert(p.roomID)
                } else {
                    minus = (minus.sum + off * p.seg.length, minus.len + p.seg.length); minusScans.insert(p.roomID)
                }
            }
            let faces = [plus, minus].filter { $0.len > 0 }.map { $0.sum / $0.len }
            let offset = faces.reduce(0, +) / Double(faces.count)
            sideCounts = (plusScans.isEmpty ? 0 : 1, minusScans.isEmpty ? 0 : 1)
            scansPerSide = (plusScans.count, minusScans.count)
            let ts = ps.flatMap { [dir.dot($0.seg.start), dir.dot($0.seg.end)] }
            let base = n * offset
            segment = Segment(base + dir * ts.min()!, base + dir * ts.max()!)
            heightM = ps.map(\.heightM).max() ?? 0
        }
    }

    // MARK: geometry tests

    /// Two faces are one wall when nearly parallel, close and overlapping along their length. Faces seen from the
    /// same side (`sameSide`) are one face scanned twice: they join as soon as they overlap by `sameFaceMinOverlapM`
    /// (two scans of an open space often cover different stretches of one wall). Rooms side by side along one outside
    /// wall never overlap there: their faces stop a wall's thickness apart.
    func sameWall(_ a: Segment, _ b: Segment, sameSide: Bool = false) -> Bool {
        guard PlanMath.lineAngleDegrees(a.vector, b.vector) <= tolerances.sharedWallMaxAngleDeg else { return false }
        let gap = max(a.lineDistance(b.midpoint), b.lineDistance(a.midpoint))
        guard gap <= tolerances.sharedWallMaxGapM else { return false }
        var need = tolerances.sharedWallMinOverlapFraction * min(a.length, b.length)
        if sameSide { need = min(need, Self.sameFaceMinOverlapM) }
        return overlap(a, b) >= need - 1e-9
    }

    /// Same-side faces overlapping by at least this much (about 1 ft) are one face.
    static let sameFaceMinOverlapM = 0.3

    func overlap(_ a: Segment, _ b: Segment) -> Double {
        let t0 = a.along(b.start), t1 = a.along(b.end)
        return max(0, min(a.length, max(t0, t1)) - max(0, min(t0, t1)))
    }

    /// A wall seen from one side only: interior if another scanned room is right behind it, else exterior. Rooms
    /// that cover the same floor as this wall's room (one open space scanned twice, not decided yet) don't count:
    /// they are on the same side, not behind it.
    func sideOfSingleFaceWall(_ c: Cluster, pieces: [Piece], loops: [String: [Segment]], partOf: [String: String],
                              sameFloor: (String, String) -> Bool) -> WallSide {
        let p = pieces[c.pieces[0]]
        let m = c.segment.midpoint
        let outward = m - p.inward * 0.4
        let ownRecords = Set(c.pieces.map { pieces[$0].recordID })
        for (scan, loop) in loops.sorted(by: { $0.key < $1.key }) {
            let record = partOf[scan] ?? scan
            guard !ownRecords.contains(record), PlanMath.isInside(outward, walls: loop) else { continue }
            if ownRecords.contains(where: { sameFloor($0, record) }) { continue }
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
