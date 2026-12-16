import CaptureModels
import Foundation

// The v2 rules of docs/PACKAGE_SCHEMA.md §7.7, ported from tools/validator/validate_package.py `check_v2`, run on the
// draft before sealing. The PLY header and pose-log contents are checked by the writers that make them (PlyWriter,
// PoseLogWriter) and again by the Python validator; here everything that can be checked from the records.
extension PackageChecker {
    static let positionToleranceFt = 0.1
    static let headingToleranceDeg = 1.0

    static func v2(_ d: VisitDraft, fileExists: (String) -> Bool) -> [String] {
        var p: [String] = []
        let pkg = V2Package(d, projectNumber: d.project.projectNumber ?? "")
        let rooms = Set(d.floorplan.rooms.map(\.id)), buildings = Set(d.floorplan.buildings.map(\.id))
        var frames: [String: ScanFrameRecord] = [:]

        // Scan frames.
        if let file = pkg.scanFrames {
            var roomFrame: [String: String] = [:]
            var reference: [String: String] = [:]
            for fr in file.frames {
                let wh = "scan frame \(fr.id)"
                if !fr.id.hasPrefix("SF-") || Identifiers.number(in: fr.id) == nil { p.append("\(wh): id must be SF-n") }
                if frames[fr.id] != nil { p.append("\(wh): frame id used twice") }
                frames[fr.id] = fr
                if fr.label.trimmingCharacters(in: .whitespaces).count < 3 { p.append("\(wh): label needs at least 3 characters") }
                for r in fr.roomIDs {
                    if !rooms.contains(r) { p.append("\(wh): room '\(r)' does not exist in this package") }
                    if let other = roomFrame[r] { p.append("\(wh): room '\(r)' is also in frame \(other) (a room scan has one frame)") }
                    roomFrame[r] = fr.id
                }
                if fr.toBuilding == nil && !NullReason.isValid(fr.nullReasons["to_building"]) {
                    p.append("\(wh): 'to_building' is null without a reason")
                }
                if fr.toBuilding != nil && fr.nullReasons["to_building"] != nil {
                    p.append("\(wh): reason given for 'to_building', which has a value")
                }
            }
            for fr in file.frames {
                guard let tie = fr.toBuilding else { continue }
                let wh = "scan frame \(fr.id) to_building"
                if !buildings.contains(tie.buildingID) { p.append("\(wh): building '\(tie.buildingID)' does not exist in this package") }
                let rigid = V2Math.isRigid(tie.transformM, level: true)
                if !rigid { p.append("\(wh): transform_m must only turn about the vertical and shift (no tilt or scale)") }
                switch tie.method {
                case .twoPoint:
                    if tie.residualIn == nil || tie.referencePointCount == nil {
                        p.append("\(wh): two_point needs residual_in and reference_point_count")
                    }
                    if let n = tie.referencePointCount, n < 2 { p.append("\(wh): two_point needs at least 2 reference points") }
                    if tie.viaFrameID != nil { p.append("\(wh): two_point has no via_frame_id") }
                case .worldMap:
                    let via = tie.viaFrameID.flatMap { frames[$0] }
                    if tie.viaFrameID == fr.id || via?.toBuilding == nil {
                        p.append("\(wh): world_map needs via_frame_id: another frame that is tied to the building")
                    } else if let v = via?.toBuilding, rigid, v.buildingID != tie.buildingID || v.verticalTied != tie.verticalTied
                                || zip(v.transformM, tie.transformM).contains(where: { abs($0 - $1) > 1e-4 }) {
                        p.append("\(wh): world_map must equal the tie of \(tie.viaFrameID ?? "") (same frame)")
                    }
                case .referenceFrame:
                    if tie.viaFrameID != nil || tie.referencePointCount != nil {
                        p.append("\(wh): reference_frame has no via_frame_id or reference_point_count")
                    }
                    if let other = reference[tie.buildingID] {
                        p.append("\(wh): building \(tie.buildingID) already has reference frame \(other)")
                    }
                    reference[tie.buildingID] = fr.id
                }
            }
        }

        func common(_ wh: String, frameID: String?, roomID: String?, started: String, ended: String) {
            if let f = frameID, frames[f] == nil { p.append("\(wh): scan frame '\(f)' is not in scan_frames.json") }
            if let r = roomID, !rooms.contains(r) { p.append("\(wh): room '\(r)' does not exist in this package") }
            if let a = Timestamps.date(started), let b = Timestamps.date(ended), b < a { p.append("\(wh): ended_at is before started_at") }
        }
        func nullRule(_ wh: String, _ field: String, isNull: Bool, _ reasons: [String: String]) {
            if isNull && !NullReason.isValid(reasons[field]) { p.append("\(wh): '\(field)' is null without a reason") }
            if !isNull && reasons[field] != nil { p.append("\(wh): reason given for '\(field)', which has a value") }
        }

        // Meshes: the record and both files.
        var meshIDs = Set<String>()
        for m in d.meshes {
            let wh = "mesh \(m.id)"
            if !m.id.hasPrefix("MESH-") || Identifiers.number(in: m.id) == nil { p.append("\(wh): id must be MESH-n") }
            if !meshIDs.insert(m.id).inserted { p.append("\(wh): mesh id used twice") }
            if m.usdzFile != PackageFormat.meshUSDZ(m.id) { p.append("\(wh): usdz_file must be '\(PackageFormat.meshUSDZ(m.id))'") }
            if m.plyFile != PackageFormat.meshPLY(m.id) { p.append("\(wh): ply_file must be '\(PackageFormat.meshPLY(m.id))'") }
            for f in [m.usdzFile, m.plyFile] where !RelativePath.isValid(f) || !fileExists(f) {
                p.append("\(wh): '\(f)' is missing (a mesh scan needs both its USDZ and its PLY)")
            }
            if m.vertexCount < 0 || m.faceCount < 0 { p.append("\(wh): counts cannot be negative") }
            if m.boundsM.min.count != 3 || m.boundsM.max.count != 3 || zip(m.boundsM.min, m.boundsM.max).contains(where: { $0 > $1 }) {
                p.append("\(wh): bounds_m needs min and max [x, y, z] with min not above max")
            }
            nullRule(wh, "scan_frame_id", isNull: m.scanFrameID == nil, m.nullReasons)
            nullRule(wh, "coverage", isNull: m.coverage == nil, m.nullReasons)
            for k in m.nullReasons.keys.sorted() where k != "scan_frame_id" && k != "coverage" {
                p.append("\(wh): null_reasons names unknown field '\(k)'")
            }
            common(wh, frameID: m.scanFrameID, roomID: m.roomID, started: m.startedAt, ended: m.endedAt)
        }

        // Videos: the record, the .mov and the pose log.
        let videoByID = Dictionary(d.videos.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var videoIDs = Set<String>()
        for v in d.videos {
            let wh = "video \(v.id)"
            if !v.id.hasPrefix("VID-") || Identifiers.number(in: v.id) == nil { p.append("\(wh): id must be VID-n") }
            if !videoIDs.insert(v.id).inserted { p.append("\(wh): video id used twice") }
            if v.file != PackageFormat.videoFile(v.id) { p.append("\(wh): file must be '\(PackageFormat.videoFile(v.id))'") }
            if v.poseLog != PackageFormat.videoPoseLog(v.id) { p.append("\(wh): pose_log must be '\(PackageFormat.videoPoseLog(v.id))'") }
            for f in [v.file, v.poseLog] where !RelativePath.isValid(f) || !fileExists(f) { p.append("\(wh): '\(f)' is missing") }
            if v.widthPx < 1 || v.heightPx < 1 || v.fpsNominal <= 0 || v.frameCount < 0 || v.durationS < 0 {
                p.append("\(wh): size, frame rate, frame count and duration must be positive")
            }
            if v.durationS > 0, Double(v.frameCount) > v.fpsNominal * v.durationS * 1.1 + 1 {
                p.append("\(wh): \(v.frameCount) frames in \(v.durationS) s is more than \(v.fpsNominal) fps allows")
            }
            if v.hasAudio { p.append("\(wh): video has no audio track in v2 (voice notes carry speech)") }
            if let c = v.continuesVideoID {
                if c == v.id || videoByID[c] == nil {
                    p.append("\(wh): continues_video_id '\(c)' is not another video in this visit")
                } else if let prev = videoByID[c], let a = Timestamps.date(prev.endedAt), let b = Timestamps.date(v.startedAt), b < a {
                    p.append("\(wh): starts before \(c) ended")
                }
            }
            nullRule(wh, "scan_frame_id", isNull: v.scanFrameID == nil, v.nullReasons)
            nullRule(wh, "intrinsics", isNull: v.intrinsics == nil, v.nullReasons)
            for k in v.nullReasons.keys.sorted() where k != "scan_frame_id" && k != "intrinsics" {
                p.append("\(wh): null_reasons names unknown field '\(k)'")
            }
            common(wh, frameID: v.scanFrameID, roomID: v.roomID, started: v.startedAt, ended: v.endedAt)
        }

        // Photo and note positions: frame exists, pose rigid, position agrees with pose and tie.
        let records = pkg.photoPositions.sorted { $0.key < $1.key }.map { ("photo \($0.key)", $0.value) }
            + pkg.notePositions.sorted { $0.key < $1.key }.map { ("note \($0.key)", $0.value) }
        for (wh, v2) in records {
            guard let pose = v2.scanPose else {
                if v2.position != nil { p.append("\(wh): position needs a scan_pose (a position comes from a pose in a tied frame)") }
                continue
            }
            guard let frame = frames[pose.frameID] else {
                p.append("\(wh): scan_pose frame '\(pose.frameID)' is not in scan_frames.json"); continue
            }
            guard V2Math.isRigid(pose.transformM, level: false) else {
                p.append("\(wh): scan_pose.transform_m is not a rotation and shift"); continue
            }
            guard let pos = v2.position else { continue }
            guard let tie = frame.toBuilding else {
                p.append("\(wh): position given, but frame \(pose.frameID) is not tied to a building"); continue
            }
            guard V2Math.isRigid(tie.transformM, level: true) else { continue }
            if tie.buildingID != pos.buildingID {
                p.append("\(wh): position is in \(pos.buildingID), its frame is tied to \(tie.buildingID)"); continue
            }
            let want = V2Math.expectedPosition(tie: tie.transformM, pose: pose.transformM)
            if abs(pos.xFt - want.x) > positionToleranceFt || abs(pos.yFt - want.y) > positionToleranceFt {
                p.append("\(wh): position differs from pose and frame")
            }
            if tie.verticalTied {
                if let z = pos.zFt, abs(z - want.z) > positionToleranceFt { p.append("\(wh): position.z_ft differs from pose and frame") }
            } else if pos.zFt != nil {
                p.append("\(wh): position.z_ft given, but frame \(pose.frameID) has no height tie")
            }
            if let h = pos.headingDeg {
                if let w = want.heading {
                    let diff = abs((h - w + 540).truncatingRemainder(dividingBy: 360) - 180)
                    if diff > headingToleranceDeg { p.append("\(wh): heading_deg differs from pose and frame") }
                } else {
                    p.append("\(wh): heading_deg given, but the camera looks nearly straight up or down")
                }
            }
        }

        // Checklist captures that name v2 items.
        for (item, prog) in d.progress.sorted(by: { $0.key < $1.key }) {
            for cap in prog.captures where (cap.hasPrefix("MESH-") && !meshIDs.contains(cap)) || (cap.hasPrefix("VID-") && !videoIDs.contains(cap)) {
                p.append("checklist \(item): capture '\(cap)' is not in this visit")
            }
        }
        return p
    }
}

/// The validator's `rigid_problem` and `expected_position`, for the checker (Capture3D.FrameMath has the same rules for
/// the capture code; CaptureCore cannot depend on Capture3D).
enum V2Math {
    static func col(_ m: [Double], _ j: Int) -> (Double, Double, Double) { (m[4 * j], m[4 * j + 1], m[4 * j + 2]) }
    static func dot(_ a: (Double, Double, Double), _ b: (Double, Double, Double)) -> Double { a.0 * b.0 + a.1 * b.1 + a.2 * b.2 }

    static func isRigid(_ m: [Double], level: Bool) -> Bool {
        guard m.count == 16, m.allSatisfy(\.isFinite) else { return false }
        if abs(m[3]) > 1e-6 || abs(m[7]) > 1e-6 || abs(m[11]) > 1e-6 || abs(m[15] - 1) > 1e-6 { return false }
        let c = [col(m, 0), col(m, 1), col(m, 2)]
        for i in 0..<3 { for j in 0..<3 where abs(dot(c[i], c[j]) - (i == j ? 1 : 0)) > 1e-3 { return false } }
        let (a, b, d) = (c[0], c[1], c[2])
        let t1 = a.0 * (b.1 * d.2 - b.2 * d.1)
        let t2 = b.0 * (a.1 * d.2 - a.2 * d.1)
        let t3 = d.0 * (a.1 * b.2 - a.2 * b.1)
        if abs(t1 - t2 + t3 - 1) > 1e-3 { return false }
        if level && (abs(b.0) > 1e-4 || abs(b.1) > 1e-4 || abs(b.2 - 1) > 1e-4 || abs(a.2) > 1e-4) { return false }
        return true
    }

    static func expectedPosition(tie m: [Double], pose: [Double]) -> (x: Double, y: Double, z: Double, heading: Double?) {
        func apply(_ v: (Double, Double, Double), _ w: Double) -> (Double, Double, Double) {
            (m[0] * v.0 + m[4] * v.1 + m[8] * v.2 + w * m[12],
             m[1] * v.0 + m[5] * v.1 + m[9] * v.2 + w * m[13],
             m[2] * v.0 + m[6] * v.1 + m[10] * v.2 + w * m[14])
        }
        let at = apply((pose[12], pose[13], pose[14]), 1)
        let fwd = apply((-pose[8], -pose[9], -pose[10]), 0)
        var heading: Double?
        if (fwd.0 * fwd.0 + fwd.1 * fwd.1).squareRoot() >= 0.2 {
            let deg = atan2(fwd.1, fwd.0) * 180 / .pi
            heading = deg < 0 ? deg + 360 : deg
        }
        let ft = 0.3048
        return (at.0 / ft, at.1 / ft, at.2 / ft, heading)
    }
}
