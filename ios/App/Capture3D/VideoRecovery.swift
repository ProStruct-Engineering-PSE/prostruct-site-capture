#if os(iOS)
import AVFoundation
import Capture3D
import CaptureCore
import CaptureModels
import FloorPlan
import Foundation

// V-B6 (Agent B): a video cut off by a crash, a force-quit or a dead battery (docs/V2_ARCHITECTURE.md §6.2, last row).
// NEEDS DEVICE TEST: reading a fragmented movie left by a killed AVAssetWriter, the frame count, the pose log repair.
// Only compiled on the macOS CI runner.
//
// At launch, for each visit still in progress: every `video/VID-n.mov` that no record names is either
// - readable: frames counted with AVAssetReader, the pose log made to match (`PoseLog.reconcile`: extra rows dropped,
//   missing rows added as null "Pose not saved before the app stopped"), and a record journaled with
//   `ended_because: app_killed_recovered` (`V2Records.videoMeta` + `addVideo`); or
// - unreadable: the files are moved to `<visit>/recovered/` (never deleted silently) and CAPTURE_VIDEO_UNREADABLE is
//   logged.
// The recorder writes a small note (`<visit>/v2_recording/VID-n.json`) when a segment starts: start time, scan frame,
// format, the segment it continues and the hottest heat level. Without the note the record says less (no frame).

/// What the recorder knows when a segment starts. Local only, never uploaded.
struct RecordingNote: Codable, Equatable {
    var videoID: String
    var startedAt: String
    var scanFrameID: String?
    var widthPx: Int
    var heightPx: Int
    var fps: Double
    var continuesVideoID: String?
    var thermalMax: ThermalLevel
}

enum VideoRecovery {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var active: Set<String> = []

    static func noteURL(_ visitFolder: URL, _ videoID: String) -> URL {
        V2Paths.recording(visitFolder).appendingPathComponent("\(videoID).json")
    }

    /// A segment starts: write its note and mark it as being recorded (recovery leaves it alone).
    static func begin(_ note: RecordingNote, visitFolder: URL) {
        lock.lock(); active.insert(note.videoID); lock.unlock()
        V2Paths.ensure(V2Paths.recording(visitFolder))
        if let data = try? JSONEncoder().encode(note) {
            try? data.write(to: noteURL(visitFolder, note.videoID), options: .atomic)
        }
    }

    /// The segment's record was journaled: its note is no longer needed.
    static func end(videoID: String, visitFolder: URL) {
        release(videoID: videoID)
        try? FileManager.default.removeItem(at: noteURL(visitFolder, videoID))
    }

    /// The segment is no longer being written in this run (recovery may handle it at the next launch).
    static func release(videoID: String) {
        lock.lock(); active.remove(videoID); lock.unlock()
    }

    private static func isActive(_ id: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return active.contains(id)
    }

    /// Recover every unrecorded video of one visit. Safe to call more than once.
    static func recover(visitFolder: URL, store: VisitStore) async {
        guard let session = try? store.open(visitID: visitFolder.lastPathComponent),
              session.draft.state != .sealed else { return }
        let videoDir = session.fileURL("video")
        let names = (try? FileManager.default.contentsOfDirectory(atPath: videoDir.path)) ?? []
        let recorded = Set(session.draft.videos.map(\.id))
        let ids = names.filter { $0.hasSuffix(".mov") }.map { String($0.dropLast(4)) }
            .filter { V2IDs.number($0, prefix: "VID") != nil && !recorded.contains($0) && !isActive($0) }.sorted()
        for id in ids { await recoverOne(id, session: session, visitFolder: visitFolder) }
    }

    private static func recoverOne(_ id: String, session: VisitSession, visitFolder: URL) async {
        let mov = session.fileURL(PackageFormat.videoFile(id))
        let poses = session.fileURL(PackageFormat.videoPoseLog(id))
        let note = (try? Data(contentsOf: noteURL(visitFolder, id))).flatMap { try? JSONDecoder().decode(RecordingNote.self, from: $0) }
        guard let read = await readMovie(mov), read.frameCount > 0 else {
            moveToRecovered([mov, poses, noteURL(visitFolder, id)], visitFolder: visitFolder)
            CaptureEvents.record(.captureVideoUnreadable, ["video_id": id, "code": ErrorCode.captureVideoUnreadable.rawValue])
            return
        }
        let fs = RealFileSystem()
        let fps = read.fps > 0 ? read.fps : (note?.fps ?? 30)
        do {
            let rows = FileManager.default.fileExists(atPath: poses.path) ? try PoseLog.read(url: poses, fileSystem: fs).rows : []
            let fixed = PoseLog.reconcile(rows, frameCount: read.frameCount, fps: fps)
            // Atomic replace (temp file in files/.tmp, fsync, rename): PoseLog.write.
            try PoseLog.write(fixed, to: poses, fileSystem: fs)

            let attrs = try? FileManager.default.attributesOfItem(atPath: mov.path)
            let modified = (attrs?[.modificationDate] as? Date) ?? Date()
            let startedAt = note?.startedAt ?? Timestamps.string(modified.addingTimeInterval(-read.durationS))
            let frameID = note?.scanFrameID.flatMap { f in
                session.draft.scanFrames?.frames.contains { $0.id == f } == true ? f : nil
            }
            let continues = note?.continuesVideoID.flatMap { c in
                session.draft.videos.contains { $0.id == c } ? c : nil
            }
            let meta = try V2Records.videoMeta(
                id: id, engineerID: session.draft.engineer.engineerID, startedAt: startedAt,
                endedAt: Timestamps.string(modified), roomID: nil, checklistItemIDs: [], scanFrameID: frameID,
                scanFrameNullReason: frameID == nil ? "The app stopped before the scan frame was known" : nil,
                thermalMax: note?.thermalMax ?? .nominal,
                recorded: VideoFormatOption(widthPx: read.width, heightPx: read.height, fps: fps),
                frameCount: read.frameCount, durationS: (read.durationS * 1000).rounded() / 1000,
                codec: ARVideoCodec.name, intrinsics: nil,
                intrinsicsNullReason: "Not saved before the app stopped", endedBecause: .appKilledRecovered,
                continuesVideoID: continues)
            try session.apply(.addVideo(meta))
            // The record now names both files: they are no longer orphans (VisitStore protects orphans from overwrites).
            session.markOrphanAttached(PackageFormat.videoFile(id))
            session.markOrphanAttached(PackageFormat.videoPoseLog(id))
            try? FileManager.default.removeItem(at: noteURL(visitFolder, id))
            CaptureEvents.record(.captureVideoRecovered, ["video_id": id, "frame_count": "\(read.frameCount)",
                                                          "pose_rows_before": "\(rows.count)"])
        } catch {
            moveToRecovered([mov, poses, noteURL(visitFolder, id)], visitFolder: visitFolder)
            CaptureEvents.record(.captureVideoUnreadable, ["video_id": id, "code": ErrorCode.captureVideoUnreadable.rawValue])
        }
    }

    /// Frames, duration, size and nominal frame rate of a (possibly cut-off, fragmented) movie. Nil = unreadable.
    static func readMovie(_ url: URL) async -> (frameCount: Int, durationS: Double, width: Int, height: Int, fps: Double)? {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let reader = try? AVAssetReader(asset: asset) else { return nil }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { return nil }
        reader.add(output)
        guard reader.startReading() else { return nil }
        var frames = 0
        var lastEnd = CMTime.zero
        while let sample = output.copyNextSampleBuffer() {
            let n = CMSampleBufferGetNumSamples(sample)
            frames += n
            let pts = CMSampleBufferGetPresentationTimeStamp(sample)
            let dur = CMSampleBufferGetDuration(sample)
            if pts.isValid {
                let end = dur.isValid ? CMTimeAdd(pts, dur) : pts
                if CMTimeCompare(end, lastEnd) > 0 { lastEnd = end }
            }
        }
        // A cut-off file can end in a read error after its last whole fragment: the frames before it still count.
        guard frames > 0 || reader.status != .failed else { return nil }
        // The size must come from the file: unreadable = an unreadable movie (never the requested size, review C).
        guard let size = try? await track.load(.naturalSize), Int(abs(size.width)) > 0, Int(abs(size.height)) > 0
        else { return nil }
        let fps = Double((try? await track.load(.nominalFrameRate)) ?? 0)
        return (frames, lastEnd.seconds.isFinite ? lastEnd.seconds : 0, Int(abs(size.width)), Int(abs(size.height)), fps)
    }

    private static func moveToRecovered(_ urls: [URL], visitFolder: URL) {
        let dest = V2Paths.recovered(visitFolder)
        V2Paths.ensure(dest)
        for url in urls where FileManager.default.fileExists(atPath: url.path) {
            let target = dest.appendingPathComponent(url.lastPathComponent)
            if FileManager.default.fileExists(atPath: target.path) {
                try? FileManager.default.moveItem(at: url, to: dest.appendingPathComponent("\(UUID().uuidString)-\(url.lastPathComponent)"))
            } else {
                try? FileManager.default.moveItem(at: url, to: target)
            }
        }
    }
}

/// The codec name written in video records (`hevc`); shared by the recorder and recovery.
enum ARVideoCodec { static let name = "hevc" }
#endif
