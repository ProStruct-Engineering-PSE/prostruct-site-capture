#if os(iOS) && canImport(ARKit)
import ARKit
import Capture3D
import CaptureCore
import CaptureModels
import FloorPlan
import SwiftUI
import UIKit

// V-B4 (Agent B): the "Record video" screen (docs/V2_IMPLEMENTATION_BRIEF.md §5.4, docs/V2_ARCHITECTURE.md §6).
// NEEDS DEVICE TEST: the chosen format, encoding, pose rows, segments, interruptions, backgrounding, heat, battery and
// space stops. Only compiled on the macOS CI runner.
//
// - Format: `VideoFormatChooser.choose` over ARKit's supported formats (4K when offered at 30 fps). The line on screen
//   and the record state the real format; width and height in the record are read back from the written file.
// - Every frame actually appended to the video gets one pose row (`PoseLogWriter`), so rows = frames.
// - `VideoPolicy` (every 5 s and on every device change): warn, stop and save, or close this segment and start the
//   next one at once (segment limit: `continues_video_id`). After an interruption or backgrounding the segment is
//   saved and "Continue video" starts the next part.
// - A note in `<visit>/v2_recording/` lets `VideoRecovery` finish the record if the app is killed mid-recording.

struct VideoRecorderScreen: View {
    @StateObject private var model: VideoRecorderModel
    @Environment(\.scenePhase) private var scenePhase
    private let onDone: () -> Void

    init(writer: VisitWriter, engineerID: String, onDone: @escaping () -> Void) {
        _model = StateObject(wrappedValue: VideoRecorderModel(writer: writer, engineerID: engineerID))
        self.onDone = onDone
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScreenCaptureBanner(area: "video").padding(.horizontal)
                content
            }
            .navigationTitle("Record video")
            .navigationBarTitleDisplayMode(.inline)
        }
        .onAppear { model.appear() }
        .onDisappear { model.disappear() }
        .onChange(of: scenePhase) { _, phase in model.scenePhaseChanged(phase) }
    }

    @ViewBuilder private var content: some View {
        if !model.supported {
            VStack(spacing: 16) {
                ContentUnavailableView("Video with position needs LiDAR", systemImage: "video.slash",
                                       description: Text(ErrorCode.captureNotSupported.userMessage))
                Button("Done") { Task { await model.end(); onDone() } }.buttonStyle(.borderedProminent)
            }
        } else {
            ZStack {
                HubARView(hub: model.hub, onTap: nil)
                    .ignoresSafeArea(edges: .bottom)
                VStack(spacing: 8) {
                    if let line = model.formatLine {
                        Text(line).font(.callout.weight(.semibold)).padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: Brand.cornerRadius))
                    }
                    ViewThatFits(in: .horizontal) {
                        HStack { chipViews }
                        VStack(alignment: .leading) { chipViews }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if let m = model.message {
                        Text(m).font(.callout.weight(.semibold)).foregroundStyle(.white).padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background((model.messageIsError ? Brand.error : Brand.accent).opacity(0.9),
                                        in: RoundedRectangle(cornerRadius: Brand.cornerRadius))
                    }
                    Spacer()
                    controls
                }
                .padding()
            }
        }
    }

    @ViewBuilder private var chipViews: some View {
        Chip(text: model.placementChip, systemImage: "mappin.and.ellipse")
        if let left = model.minutesLeftText { Chip(text: left, systemImage: "internaldrive") }
        ForEach(model.warnings, id: \.self) { Chip(text: $0, systemImage: "exclamationmark.triangle.fill", tint: Brand.warning) }
    }

    private var controls: some View {
        VStack(spacing: 8) {
            HStack(spacing: 16) {
                Text(model.timerText).font(.title2.monospacedDigit())
                if model.partNumber > 1 { Text("Part \(model.partNumber)").font(.headline) }
                if model.status.tracking != .normal && model.phase == .recording {
                    Text(CaptureText.movingSlowly).foregroundStyle(Brand.warning)
                }
            }
            HStack(spacing: 12) {
                switch model.phase {
                case .ready:
                    Button("Start recording") { model.startRecording() }
                        .buttonStyle(.borderedProminent)
                        .disabled(model.findingEarlier)
                    Button("Done") { Task { await model.end(); onDone() } }.buttonStyle(.bordered)
                case .recording:
                    Button("Stop recording") { Task { await model.stopRecording() } }
                        .buttonStyle(.borderedProminent).tint(Brand.error)
                case .interrupted:
                    Button("Continue video") { model.continueVideo() }.buttonStyle(.borderedProminent)
                    Button("Done") { Task { await model.end(); onDone() } }.buttonStyle(.bordered)
                case .finishing:
                    ProgressView("Saving the video…")
                }
                VStack(spacing: 2) {
                    Button { model.takePhoto() } label: { Label("Take photo", systemImage: "camera") }
                        .buttonStyle(.bordered)
                        .disabled(!model.canTakePhoto)
                    if model.phase == .recording {
                        Text(CaptureText.photoBlockedByVideo).font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
            if model.findingEarlier { Text("Wait while the earlier scan is found (up to 30 s).").font(.caption) }
            if let p = model.lastSaved { Text(p).font(.caption) }
        }
        .controlSize(.large)
        .padding(10)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))
    }
}

/// What the recorder screen shows from the frame queue, about twice a second.
struct VideoLiveStatus: Equatable {
    var frames = 0
    var elapsedS: Double = 0
    var bytes: Int64 = 0
    var tracking: TrackingState = .notAvailable
}

/// The video session's delegate: appends each camera frame to the writer and its pose row to the pose log, on its own
/// serial queue. ARFrames are never kept beyond the callback.
final class VideoFrameSink: NSObject, ARSessionDelegate, @unchecked Sendable {
    let queue = DispatchQueue(label: "com.prostructengineering.sitecapture.video", qos: .userInitiated)

    // Only touched on `queue`.
    private var writer: ARVideoWriter?
    private var poseLog: PoseLogWriter?
    private var intrinsics: CameraIntrinsics?
    private var failed = false
    private var lastStatus: TimeInterval = 0
    private var lastBytesCheck: TimeInterval = 0
    private var status = VideoLiveStatus()
    private let relocalise = RelocaliseWatcher()
    private var watching = false

    var onStatus: ((VideoLiveStatus) -> Void)?
    var onInterrupted: (() -> Void)?
    var onInterruptionEnded: (() -> Void)?
    var onRelocalised: ((Int) -> Void)?
    /// The pose log could not be written (storage).
    var onWriteFailed: (() -> Void)?
    /// AVAssetWriter failed mid-recording (review C): stop and tell the engineer.
    var onEncoderFailed: (() -> Void)?

    func attach(to session: ARSession, watchRelocalisation: Bool) {
        queue.sync {
            watching = watchRelocalisation
            if watchRelocalisation { relocalise.start() } else { relocalise.stop() }
        }
        session.delegateQueue = queue
        session.delegate = self
    }

    var relocalisationTimedOut: Bool { queue.sync { watching && relocalise.timedOut } }
    func stopWatchingRelocalisation() { queue.async { self.watching = false; self.relocalise.stop() } }

    func startSegment(writer: ARVideoWriter, poseLog: PoseLogWriter) {
        queue.async {
            self.writer = writer
            self.poseLog = poseLog
            self.intrinsics = nil
            self.failed = false
            self.status = VideoLiveStatus(tracking: self.status.tracking)
        }
    }

    /// Stop feeding the segment and hand back its writer, pose log and intrinsics.
    func stopSegment() async -> (writer: ARVideoWriter, poseLog: PoseLogWriter, intrinsics: CameraIntrinsics?)? {
        await withCheckedContinuation { cont in
            queue.async {
                guard let w = self.writer, let p = self.poseLog else { cont.resume(returning: nil); return }
                let i = self.intrinsics
                self.writer = nil
                self.poseLog = nil
                cont.resume(returning: (w, p, i))
            }
        }
    }

    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        status.tracking = ARTracking.state(frame.camera.trackingState).0
        if watching, relocalise.update(frame.camera.trackingState) {
            watching = false
            let seconds = relocalise.elapsedS
            DispatchQueue.main.async { self.onRelocalised?(seconds) }
        }
        var appended = false
        if let writer, poseLog != nil, !failed {
            switch writer.append(frame) {
            case .appended: appended = true
            case .dropped: break
            case .failed:
                failed = true
                DispatchQueue.main.async { self.onEncoderFailed?() }
            }
        }
        if appended, let writer, let poseLog {
            let row = ARVideoWriter.poseRow(index: writer.frameCount - 1, timeS: writer.lastFrameS, camera: frame.camera)
            do {
                try poseLog.append(row)
            } catch {
                failed = true
                DispatchQueue.main.async { self.onWriteFailed?() }
            }
            if intrinsics == nil {
                intrinsics = ARVideoWriter.intrinsics(frame.camera, recordedWidth: writer.format.widthPx,
                                                      recordedHeight: writer.format.heightPx)
            }
            status.frames = writer.frameCount
            status.elapsedS = writer.lastFrameS
            if frame.timestamp - lastBytesCheck >= 1 {
                lastBytesCheck = frame.timestamp
                status.bytes = writer.bytesOnDisk
            }
        }
        if frame.timestamp - lastStatus >= 0.5 {
            lastStatus = frame.timestamp
            let s = status
            DispatchQueue.main.async { self.onStatus?(s) }
        }
    }

    func sessionWasInterrupted(_ session: ARSession) { DispatchQueue.main.async { self.onInterrupted?() } }
    func sessionInterruptionEnded(_ session: ARSession) { DispatchQueue.main.async { self.onInterruptionEnded?() } }
    func sessionShouldAttemptRelocalization(_ session: ARSession) -> Bool { true }
    func session(_ session: ARSession, didFailWithError error: Error) { DispatchQueue.main.async { self.onInterrupted?() } }
}

@MainActor
final class VideoRecorderModel: ObservableObject {
    enum Phase { case ready, recording, interrupted, finishing }

    private struct Segment {
        let id: String
        let startedAt: String
        let continues: String?
    }

    let writer: VisitWriter
    let engineerID: String
    let hub = ARSessionHub.shared
    let monitor = CaptureConditionsMonitor()
    let supported = MeshScanAdapter.isSupported
    private let sink = VideoFrameSink()
    /// Until a format is chosen: the highest bit rate (never optimistic). Then the chosen format's real bit rate.
    private var policy = VideoPolicy()

    @Published var phase: Phase = .ready
    @Published var status = VideoLiveStatus()
    @Published var formatLine: String?
    @Published var placementChip = CaptureText.notPlacedYet
    @Published var minutesLeftText: String?
    @Published var warnings: [String] = []
    @Published var message: String?
    @Published var messageIsError = false
    @Published var timerText = CaptureText.timer(0)
    @Published var partNumber = 1
    @Published var lastSaved: String?
    @Published private(set) var findingEarlier = false

    private var option: VideoFormatOption?
    private var arFormat: ARConfiguration.VideoFormat?
    private var frameID: String?
    private var viaFrameID: String?
    private var candidate: String?
    private var current: Segment?
    private var lastSavedID: String?
    private var timer: Timer?
    private var ended = false

    init(writer: VisitWriter, engineerID: String) {
        self.writer = writer
        self.engineerID = engineerID
    }

    static let encoderFailedMessage = "The iPad stopped writing the video, so recording stopped. Check the saved part, then try again."

    var canTakePhoto: Bool { phase != .recording && phase != .finishing && frameID != nil }

    func appear() {
        guard supported else {
            CaptureEvents.record(.captureVideoStopped, ["code": ErrorCode.captureNotSupported.rawValue])
            return
        }
        hub.visitFolder = V2Paths.visitFolder(writer)
        let formats = ARWorldTrackingConfiguration.supportedVideoFormats
        let rec4K = ARWorldTrackingConfiguration.recommendedVideoFormatFor4KResolution
        guard let choice = VideoFormatChooser.choose(formats.map(\.option), recommended4K: rec4K?.option),
              let chosen = formats.first(where: { $0.option == choice }) ?? (rec4K?.option == choice ? rec4K : nil)
        else {
            show(ErrorCode.captureNotSupported.userMessage, error: true)
            return
        }
        option = choice
        arFormat = chosen
        policy = VideoPolicy(format: choice)  // minutes left at the bit rate the recorder really writes (review C)
        formatLine = "Recording at \(VideoFormatChooser.describe(choice)) (this iPad's best with position tracking)"
        CaptureEvents.record(.captureArFormatChosen, ["width_px": "\(choice.widthPx)", "height_px": "\(choice.heightPx)",
                                                      "fps": "\(choice.fps)"])
        sink.onStatus = { [weak self] s in self?.statusChanged(s) }
        sink.onInterrupted = { [weak self] in self?.monitor.setSessionInterrupted(true) }
        sink.onInterruptionEnded = { [weak self] in self?.monitor.setSessionInterrupted(false) }
        sink.onRelocalised = { [weak self] seconds in self?.relocalised(seconds) }
        sink.onWriteFailed = { [weak self] in
            guard let self else { return }
            Task { await self.finishSegment(.storageLow, message: ErrorCode.captureSpaceStop.userMessage) }
        }
        sink.onEncoderFailed = { [weak self] in
            guard let self, self.current != nil else { return }
            CaptureEvents.record(.storeWriteFailed, ["code": ErrorCode.storeWriteFailed.rawValue, "area": "video_encoder"])
            Task { await self.finishSegment(.interrupted, message: VideoRecorderModel.encoderFailedMessage) }
        }
        candidate = ScanFrames.relocalisationCandidate(writer: writer)
        startSession(map: candidate.flatMap { hub.loadWorldMap(frameID: $0) })
        monitor.onChange = { [weak self] c in self?.evaluate(c) }
        monitor.start()
    }

    private func startSession(map: ARWorldMap?) {
        sink.attach(to: hub.begin(.video, initialWorldMap: map, videoFormat: arFormat), watchRelocalisation: map != nil)
        hub.currentFrameID = frameID
        guard map != nil, let candidate else { findingEarlier = false; return }
        findingEarlier = true
        placementChip = CaptureText.findingEarlier
        CaptureEvents.record(.captureRelocaliseStarted, ["frame_id": candidate])
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.findingEarlier, self.sink.relocalisationTimedOut else { return }
                self.timer?.invalidate()
                self.findingEarlier = false
                self.placementChip = CaptureText.notPlacedYet
                CaptureEvents.record(.captureRelocaliseFailed, ["frame_id": self.candidate ?? "",
                                                                "code": ErrorCode.relocaliseFailed.rawValue])
                self.sink.stopWatchingRelocalisation()
                self.candidate = nil
                self.startSession(map: nil)
            }
        }
    }

    private func relocalised(_ seconds: Int) {
        guard findingEarlier, let via = candidate else { return }
        timer?.invalidate()
        findingEarlier = false
        viaFrameID = via
        placementChip = CaptureText.placed(sameAs: via)
        CaptureEvents.record(.captureRelocaliseDone, ["frame_id": via, "seconds": "\(seconds)"])
    }

    private func statusChanged(_ s: VideoLiveStatus) {
        status = s
        guard current != nil else { return }
        timerText = CaptureText.timer(s.elapsedS)
        monitor.setSegment(elapsedS: s.elapsedS, bytes: s.bytes)
    }

    private func evaluate(_ c: CaptureConditions) {
        minutesLeftText = "About \(Int(policy.minutesLeft(freeBytes: c.freeBytes))) min of video left"
        switch policy.evaluate(c) {
        case .carryOn:
            warnings = []
        case .warn(let list):
            warnings = list.filter { if case .spaceLow = $0 { return false } else { return true } }
                .map(CaptureText.warning)
        case .finish(let reason, let code):
            guard current != nil else { return }
            Task { await finishSegment(reason, message: CaptureText.autoStop(reason, code)) }
        case .finishAndContinue:
            guard current != nil else { return }
            Task {
                if let id = await finishSegment(.segmentLimit, message: nil) { startSegment(continuing: id) }
            }
        }
    }

    func startRecording() {
        monitor.refresh()
        if let code = policy.canStart(monitor.conditions) {
            show(code.userMessage, error: true)
            return
        }
        if frameID == nil {
            do {
                let id = try ScanFrames.open(label: "Video", writer: writer)
                frameID = id
                if let via = viaFrameID, let viaTie = ScanFrames.tie(of: via, in: writer.draft) {
                    try ScanFrames.tie(id, SharedFrame.worldMapTie(copying: viaTie, viaFrameID: via), writer: writer)
                    CaptureEvents.record(.captureFrameTied, ["frame_id": id, "method": TieMethod.worldMap.rawValue,
                                                             "via_frame_id": via])
                }
            } catch {
                show(ErrorCode.storeWriteFailed.userMessage, error: true)
                return
            }
        }
        hub.currentFrameID = frameID
        monitor.resetThermalMax()
        partNumber = 0
        startSegment(continuing: nil)
    }

    func continueVideo() {
        monitor.refresh()
        if let code = policy.canStart(monitor.conditions) {
            show(code.userMessage, error: true)
            return
        }
        hub.resume()
        startSegment(continuing: lastSavedID)
    }

    private func startSegment(continuing previous: String?) {
        guard let option, let frameID else { return }
        let id = V2IDs.nextVideoID(writer)
        let mov = writer.fileURL(PackageFormat.videoFile(id))
        let poses = writer.fileURL(PackageFormat.videoPoseLog(id))
        V2Paths.ensure(mov.deletingLastPathComponent())
        do {
            let w = try ARVideoWriter(url: mov, format: option, bitrateBps: VideoFormatChooser.bitrateBps(for: option))
            let log = try PoseLogWriter(url: poses, fileSystem: RealFileSystem())
            let startedAt = CaptureClock.now()
            VideoRecovery.begin(RecordingNote(videoID: id, startedAt: startedAt, scanFrameID: frameID,
                                              widthPx: option.widthPx, heightPx: option.heightPx, fps: option.fps,
                                              continuesVideoID: previous, thermalMax: monitor.thermalMax),
                                visitFolder: V2Paths.visitFolder(writer))
            sink.startSegment(writer: w, poseLog: log)
            current = Segment(id: id, startedAt: startedAt, continues: previous)
            hub.isRecordingVideo = true
            partNumber = previous == nil ? 1 : partNumber + 1
            timerText = CaptureText.timer(0)
            message = nil
            phase = .recording
            CaptureEvents.record(.captureVideoStarted, ["video_id": id, "frame_id": frameID,
                                                        "width_px": "\(option.widthPx)", "height_px": "\(option.heightPx)",
                                                        "fps": "\(option.fps)", "part": "\(partNumber)"])
        } catch {
            try? FileManager.default.removeItem(at: mov)
            try? FileManager.default.removeItem(at: poses)
            CaptureEvents.record(.storeWriteFailed, ["code": ErrorCode.storeWriteFailed.rawValue, "area": "video"])
            show(ErrorCode.storeWriteFailed.userMessage, error: true)
        }
    }

    func stopRecording() async {
        _ = await finishSegment(.stopped, message: nil)
    }

    /// Close the segment, journal its record. Returns its ID when saved.
    @discardableResult
    private func finishSegment(_ reason: CaptureEndReason, message text: String?) async -> String? {
        guard let seg = current, let option else { return nil }
        current = nil
        phase = .finishing
        let folder = V2Paths.visitFolder(writer)
        defer {
            hub.isRecordingVideo = current != nil
            monitor.setSegment(elapsedS: 0, bytes: 0)
        }
        guard let parts = await sink.stopSegment() else {
            phase = .ready
            return nil
        }
        let frameCount = parts.writer.frameCount
        do {
            let result = try await parts.writer.finish()
            try parts.poseLog.close()
            let recorded = VideoFormatOption(widthPx: result.width, heightPx: result.height, fps: option.fps)
            let measuredNote = result.measuredFps.map { V2Records.measuredFpsNote($0) }
            let meta = try V2Records.videoMeta(
                id: seg.id, engineerID: engineerID, startedAt: seg.startedAt, endedAt: CaptureClock.now(), roomID: nil,
                checklistItemIDs: [], scanFrameID: frameID, scanFrameNullReason: frameID == nil ? "No scan frame was saved" : nil,
                thermalMax: monitor.thermalMax, recorded: recorded, frameCount: result.frameCount,
                durationS: result.durationS, codec: ARVideoWriter.codec, intrinsics: parts.intrinsics,
                intrinsicsNullReason: parts.intrinsics == nil ? "ARKit gave no camera intrinsics for this video" : nil,
                endedBecause: reason, continuesVideoID: seg.continues, note: measuredNote)
            try writer.apply(.addVideo(meta))
            VideoRecovery.end(videoID: seg.id, visitFolder: folder)
            lastSavedID = seg.id
            lastSaved = "Saved \(seg.id) (\(CaptureText.timer(result.durationS)))"
            let event: LogEvent = reason == .stopped ? .captureVideoStopped : .captureVideoSegmentSaved
            CaptureEvents.record(event, ["video_id": seg.id, "frame_count": "\(result.frameCount)",
                                         "duration_s": "\(Int(result.durationS))", "ended_because": reason.rawValue,
                                         "width_px": "\(result.width)", "height_px": "\(result.height)"])
            if reason == .interrupted || reason == .appBackgrounded {
                CaptureEvents.record(.captureVideoInterrupted, ["video_id": seg.id, "ended_because": reason.rawValue,
                                                                "code": ErrorCode.captureInterrupted.rawValue])
                phase = .interrupted
            } else {
                phase = .ready
            }
            if let text { show(text, error: true) }
            return seg.id
        } catch {
            try? parts.poseLog.close()
            if frameCount == 0 {
                // Nothing was written: no file to keep.
                try? FileManager.default.removeItem(at: writer.fileURL(PackageFormat.videoFile(seg.id)))
                try? FileManager.default.removeItem(at: writer.fileURL(PackageFormat.videoPoseLog(seg.id)))
                VideoRecovery.end(videoID: seg.id, visitFolder: folder)
                show("Nothing was recorded. Try again.", error: true)
            } else {
                // Keep the files and the recording note: VideoRecovery finishes the record at the next launch.
                VideoRecovery.release(videoID: seg.id)
                CaptureEvents.record(.storeWriteFailed, ["code": ErrorCode.storeWriteFailed.rawValue, "area": "video",
                                                         "video_id": seg.id])
                show("The video couldn't be finished here. It will be checked the next time the app opens.", error: true)
            }
            phase = (reason == .interrupted || reason == .appBackgrounded) ? .interrupted : .ready
            return nil
        }
    }

    func takePhoto() {
        guard canTakePhoto else { return }
        Task {
            do {
                let meta = try await HubPhoto.take(hub: hub, writer: writer, engineerID: engineerID)
                lastSaved = "Photo \(meta.id) saved"
            } catch PhotoRejected.blank {
                show(PhotoCheck.blankMessage, error: true)
            } catch {
                show("The photo couldn't be saved. Try again.", error: true)
            }
        }
    }

    func scenePhaseChanged(_ phase: ScenePhase) {
        switch phase {
        case .background where current != nil:
            // Finish the segment inside a background task so iOS gives the app time to close the file.
            var task = UIBackgroundTaskIdentifier.invalid
            task = UIApplication.shared.beginBackgroundTask(withName: "save-video") {
                UIApplication.shared.endBackgroundTask(task)
            }
            Task {
                await finishSegment(.appBackgrounded, message: ErrorCode.captureInterrupted.userMessage)
                UIApplication.shared.endBackgroundTask(task)
            }
        case .active where self.phase == .interrupted:
            hub.resume()
        default:
            break
        }
    }

    /// "Done": save a recording in progress, save this session's world map, stop the session.
    func end() async {
        guard !ended else { return }
        if current != nil { await finishSegment(.stopped, message: nil) }
        ended = true
        timer?.invalidate()
        monitor.stop()
        if supported {
            if let frameID { await hub.saveWorldMap(frameID: frameID) }
            hub.end()
        }
    }

    func disappear() {
        guard !ended else { return }
        ended = true
        timer?.invalidate()
        monitor.stop()
        if current != nil {
            // Leaving without "Done" (should not happen: the screen has no other way out). The files stay; the
            // recording note lets VideoRecovery finish the record at the next launch.
            if let seg = current { VideoRecovery.release(videoID: seg.id) }
            current = nil
        }
        if supported { hub.end() }
    }

    private func show(_ text: String, error: Bool) {
        message = text
        messageIsError = error
    }
}
#endif
