#if os(iOS)
import AVFoundation
import Capture3D
import CaptureModels
import FloorPlan
import Speech
import SwiftUI
import UIKit
import VisitFlow

// B-07: voice notes (hold to talk; a short tap starts and a second tap stops, D-SPEC-1). NEEDS DEVICE TEST: microphone, recording quality, on-device speech recognition.
//
// Start: record AAC (.m4a) to a temp file. Stop: move it into the visit (notes/NOTE_nnn.m4a), save the note with
// transcript null ("Transcription did not finish"), then transcribe the saved file ON DEVICE only
// (requiresOnDeviceRecognition) and save the note again with the text, or null + the reason. The transcript is
// package data only: it is never logged (capture.transcript_failed carries the note ID and a reason code).
// v2 (V-B1): `scan_pose` is the iPad's pose from ARSessionHub when recording started, with `position` through the
// frame's tie (both null with a reason in a visit with scan frames when no AR session ran). NEEDS DEVICE TEST.

/// What the note is about. Agent C passes it in.
public struct NoteContext: Equatable, Sendable {
    public var roomID: String?
    public var photoID: String?
    public var checklistItemID: String?
    public init(roomID: String? = nil, photoID: String? = nil, checklistItemID: String? = nil) {
        self.roomID = roomID; self.photoID = photoID; self.checklistItemID = checklistItemID
    }
}

@MainActor
final class VoiceNoteRecorder: ObservableObject {
    @Published var recording = false
    /// Asking for the microphone or setting up; the button shows "Starting…".
    @Published private(set) var starting = false
    @Published var status: String?
    /// The microphone permission is off: the screen offers Open Settings.
    @Published private(set) var micDenied = false
    /// When the recording started (for the time shown while recording).
    @Published private(set) var startedAt = Date()
    private var recorder: AVAudioRecorder?
    private var tempURL: URL?
    /// The engineer still wants to record. Checked again after the permission prompt, so a stop tapped (or a hold
    /// released) while the prompt was up never leaves the mic on.
    private var wanted = false

    func begin() async {
        wanted = true
        guard !recording, !starting else { return }
        starting = true
        defer { starting = false }
        guard await AVAudioApplication.requestRecordPermission() else {
            micDenied = true
            status = "Microphone access is off. Open Settings and turn on Microphone for Site Capture to record notes."
            wanted = false
            return
        }
        micDenied = false
        guard wanted else { return }
        do {
            let audio = AVAudioSession.sharedInstance()
            try audio.setCategory(.playAndRecord, mode: .spokenAudio, options: [.defaultToSpeaker, .allowBluetooth])
            try audio.setActive(true)
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).m4a")
            let settings: [String: Any] = [
                AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
                AVSampleRateKey: 44_100,
                AVNumberOfChannelsKey: 1,
                AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue,
            ]
            let r = try AVAudioRecorder(url: url, settings: settings)
            guard r.record() else { throw CaptureFailure.noImage }
            recorder = r; tempURL = url; startedAt = Date(); recording = true; status = nil
        } catch {
            wanted = false
            status = "Couldn't start recording. Try again."
        }
    }

    /// Stop, then check the finished file (A1): its own length, not the recorder clock, and whether it holds any sound.
    /// Returns the temp file and the file's length, or nil (with `status` saying why) when it must not be saved.
    func end() -> (URL, Double)? {
        wanted = false
        guard recording, let r = recorder, let url = tempURL else { return nil }
        let heldS = Date().timeIntervalSince(startedAt)
        r.stop()
        recording = false
        recorder = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        let (fileS, peak) = Self.measure(url)
        switch VoiceNoteCheck.evaluate(fileDurationS: fileS, heldS: heldS, peakDB: peak) {
        case .ok(let d):
            return (url, d)
        case .rejected(let why):
            try? FileManager.default.removeItem(at: url)
            do {
                CaptureEvents.record(.captureVoiceNoteRejected, [
                    "reason": why.code, "held_s": String(format: "%.1f", heldS),
                    "file_s": fileS.map { String(format: "%.2f", $0) } ?? "",
                    "screen_captured": "\(ScreenCapture.isCaptured)",
                ])
            }
            status = why.message
            return nil
        }
    }

    /// Length of the audio file in seconds and its loudest sample in dB full scale (nil when unreadable).
    nonisolated static func measure(_ url: URL) -> (Double?, Float?) {
        guard let f = try? AVAudioFile(forReading: url) else { return (nil, nil) }
        let rate = f.processingFormat.sampleRate
        let frames = f.length
        let duration = rate > 0 ? Double(frames) / rate : nil
        guard let buf = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: 16_384) else { return (duration, nil) }
        var peak: Float = 0
        while f.framePosition < frames {
            do { try f.read(into: buf) } catch { return (duration, nil) }
            if buf.frameLength == 0 { break }
            guard let ch = buf.floatChannelData else { return (duration, nil) }
            for c in 0..<Int(buf.format.channelCount) {
                for i in 0..<Int(buf.frameLength) { peak = max(peak, abs(ch[c][i])) }
            }
        }
        return (duration, peak > 0 ? 20 * log10(peak) : -160)
    }
}

enum OnDeviceTranscriber {
    enum Outcome {
        case text(String)
        /// Null transcript: the reason for the package and a short code for the log.
        case none(reason: String, code: String)
    }

    static func transcribe(_ url: URL, locale: Locale) async -> Outcome {
        let auth: SFSpeechRecognizerAuthorizationStatus = await withCheckedContinuation { cont in
            SFSpeechRecognizer.requestAuthorization { cont.resume(returning: $0) }
        }
        guard auth == .authorized else {
            return .none(reason: "Speech recognition permission is off for Site Capture", code: "not_authorized")
        }
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.isAvailable,
              recognizer.supportsOnDeviceRecognition else {
            return .none(reason: CaptureMeta.transcriptUnavailableReason, code: "unavailable")
        }
        let request = SFSpeechURLRecognitionRequest(url: url)
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = false
        return await withCheckedContinuation { cont in
            var finished = false
            let lock = NSLock()
            func finish(_ o: Outcome) {
                lock.lock(); defer { lock.unlock() }
                guard !finished else { return }
                finished = true
                cont.resume(returning: o)
            }
            let task = recognizer.recognitionTask(with: request) { result, error in
                if let error {
                    _ = error
                    finish(.none(reason: CaptureMeta.transcriptFailedReason, code: "recognition_error"))
                } else if let result, result.isFinal {
                    finish(.text(result.bestTranscription.formattedString))
                }
            }
            // Never hang: give up after 60 s.
            DispatchQueue.global().asyncAfter(deadline: .now() + 60) {
                task.cancel()
                finish(.none(reason: CaptureMeta.transcriptFailedReason, code: "timeout"))
            }
        }
    }
}

/// Voice note. Spec: "hold a button and talk": the recording runs while the button is held and is saved on letting go.
/// A short tap starts, and a second tap stops and saves, for people who prefer it (gloves, long notes, VoiceOver;
/// D-SPEC-1). The rules are VoiceNotePress / NoteTie (VisitFlow, tested on Linux). The note is tied to the screen's room
/// and the photo just taken (NoteTie), and in v2 to the active scan through its scan pose. `onSaved` gets its tags
/// (again once the transcript is ready).
public struct VoiceNoteButton: View {
    private let writer: VisitWriter
    private let engineerID: String
    private let context: NoteContext
    private let onSaved: (NoteMeta) -> Void
    /// With something to its right the button is a small microphone; while recording it takes the whole width.
    private let trailing: AnyView?
    @StateObject private var recorder = VoiceNoteRecorder()
    @GestureState private var pressing = false
    /// v2: the iPad's pose when recording started (ARSessionHub), and whether one was asked for.
    @State private var startPose: ScanPose?
    @Environment(\.openURL) private var openURL
    /// When the finger went down, and whether a recording was already running then (so this touch is a "stop").
    @State private var pressedAt: Date?
    @State private var stopOnRelease = false
    /// The finger has been down for a hold: the button says "Let go to save".
    @State private var holding = false
    /// Room and photo the note is tied to, fixed when recording starts.
    @State private var tie: (roomID: String?, photoID: String?) = (nil, nil)

    public init(writer: VisitWriter, engineerID: String, context: NoteContext, trailing: AnyView? = nil,
                onSaved: @escaping (NoteMeta) -> Void) {
        self.writer = writer; self.engineerID = engineerID; self.context = context; self.trailing = trailing
        self.onSaved = onSaved
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if compact { messages }
            HStack(spacing: 10) {
                button
                if let trailing, !recorder.recording { trailing }
            }
            if !compact { messages }
        }
        // Leaving the screen while recording saves what was said instead of leaving the microphone on.
        .onDisappear { if recorder.recording { stopAndSave() } }
        // In the bar, "saved" goes away by itself.
        .task(id: recorder.status) {
            guard compact, recorder.status != nil, !recorder.micDenied else { return }
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled { recorder.status = nil }
        }
    }

    private var compact: Bool { trailing != nil }

    private var button: some View {
            control
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .updating($pressing) { _, state, _ in state = true }
                )
                .onChange(of: pressing) { _, isDown in isDown ? pressDown() : pressUp() }
                .accessibilityElement(children: .ignore)
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel(VoiceNotePress.accessibilityLabel(recording: recorder.recording))
                .accessibilityValue(recorder.recording ? "Recording" : "")
                .accessibilityHint(VoiceNotePress.accessibilityHint(recording: recorder.recording))
                .accessibilityAction { toggle() }
                .accessibilityIdentifier("voice-note")
    }

    @ViewBuilder private var messages: some View {
            ScreenCaptureBanner(area: "voice_note")
            if let s = recorder.status {
                Text(s).font(.callout).foregroundStyle(recorder.micDenied ? Brand.error : .secondary)
            }
            if recorder.micDenied {
                Button {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                } label: { Label("Open Settings", systemImage: "gear") }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
            }
    }

    /// The big button: idle ("Hold to talk"), starting, or recording with a red dot, the time and "Let go to save"
    /// (while held) or "Tap to stop and save" (started by a tap).
    @ViewBuilder private var control: some View {
        HStack(spacing: 12) {
            if recorder.recording {
                Circle().fill(.white).frame(width: 14, height: 14)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    TimelineView(.periodic(from: recorder.startedAt, by: 1)) { ctx in
                        Text("Recording \(Self.clock(ctx.date.timeIntervalSince(recorder.startedAt)))")
                            .font(.headline.monospacedDigit())
                    }
                    Text(VoiceNotePress.recordingHint(held: holding)).font(.callout)
                }
                Spacer(minLength: 0)
                Image(systemName: "stop.circle.fill").font(.title)
            } else if compact {
                Image(systemName: recorder.starting ? "hourglass" : "mic.fill").font(.title3)
            } else {
                Image(systemName: recorder.starting ? "hourglass" : "mic.fill").font(.title2)
                VStack(alignment: .leading, spacing: 0) {
                    Text(recorder.starting ? "Starting…" : VoiceNotePress.idleTitle).font(.headline)
                    Text(VoiceNotePress.idleSubtitle).font(.callout).opacity(0.9)
                }
                Spacer(minLength: 0)
            }
        }
        .foregroundStyle(compact && !recorder.recording ? Brand.accent : .white)
        .padding(.horizontal, compact && !recorder.recording ? 0 : 16)
        .frame(width: compact && !recorder.recording ? 56 : nil)
        .frame(minHeight: compact ? Brand.fieldTapHeight : Brand.fieldTapHeight + 6)
        .frame(maxWidth: compact ? (recorder.recording ? .infinity : 56) : 420)
        .background(recorder.recording ? Brand.error : compact ? Brand.accent.opacity(0.12) : Brand.accent,
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .contentShape(Rectangle())
    }

    /// "0:07", "1:23".
    static func clock(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds))
        return "\(s / 60):" + String(format: "%02d", s % 60)
    }

    private func pressDown() {
        let down = Date()
        pressedAt = down
        let r = VoiceNotePress.pressDown(recording: recorder.recording)
        stopOnRelease = r.stopOnRelease
        if r.action == .start {
            begin()
            // Still down after the hold time: this is hold to talk.
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(VoiceNotePress.holdSeconds))
                if pressedAt == down { holding = true }
            }
        }
    }

    /// Letting go after a hold, or the second tap, stops and saves. A short first tap leaves the recording running.
    private func pressUp() {
        let held = pressedAt.map { Date().timeIntervalSince($0) } ?? 0
        pressedAt = nil
        holding = false
        if VoiceNotePress.release(heldSeconds: held, stopOnRelease: stopOnRelease) == .stop { stopAndSave() }
        stopOnRelease = false
    }

    /// VoiceOver and other assistive activation: start, or stop and save.
    private func toggle() {
        if recorder.recording { stopAndSave() } else { begin() }
    }

    /// Start recording. v2: scan_pose at record start (the hub's session, or a running RoomPlan scan's frame).
    private func begin() {
        tie = NoteTie.resolve(roomID: context.roomID, photoID: context.photoID, photos: writer.draft.photos, now: Date())
        startPose = ARSessionHub.shared.currentPose()
            ?? ActiveScan.shared.currentScanPose(draft: writer.draft)
        Task { await recorder.begin() }
    }

    private func stopAndSave() {
        guard let (url, duration) = recorder.end() else { return }
        let tie = self.tie // fixed for this note, even if a new recording starts while it is transcribed
        let id = CaptureMeta.nextNoteID(in: writer.draft, fileExists: { FileManager.default.fileExists(atPath: writer.fileURL($0).path) })
        let path = PackageFormat.noteAudio(id)
        let name = CaptureNames.note(id)
        let locale = Locale.current
        let localeID = locale.identifier.replacingOccurrences(of: "_", with: "-")
        let recordedAt = CaptureClock.now()
        // v2: scan_pose + position (or both null with the reason in a visit with scan frames; nil = v0.1 note).
        let inRoomScan = ActiveScan.shared.arSession != nil
        let v2 = ScanFrames.v2Position(pose: startPose, draft: writer.draft,
                                       reason: inRoomScan ? ScanFrames.roomScanReason : V2Records.noARSessionReason)
        func meta(_ transcript: String?, _ reason: String?) throws -> NoteMeta {
            try CaptureMeta.note(id: id, recordedAt: recordedAt, recordedBy: engineerID, durationS: duration,
                                         roomID: tie.roomID, photoID: tie.photoID,
                                         checklistItemID: context.checklistItemID, transcript: transcript,
                                         transcriptNullReason: reason, locale: localeID)
        }
        do {
            // Audio file first (atomic move), then the note. Saved before transcribing, so a crash keeps the audio.
            try writer.importFile(from: url, to: path)
            let first = try meta(nil, "Transcription did not finish")
            try writer.apply(.addNote(first))
            // v2 entry right after the note (capture_v2.json; D-30: never in the note's JSON).
            if let v2 { try writer.apply(.setV2Position(recordID: id, v2)) }
            onSaved(first)
            recorder.status = "\(name) saved. Writing out the words on this device…"
        } catch {
            CaptureEvents.record(.storeWriteFailed, ["code": ErrorCode.storeWriteFailed.rawValue, "area": "voice_note"])
            recorder.status = ErrorCode.storeWriteFailed.userMessage
            return
        }
        Task { @MainActor in
            let outcome = await OnDeviceTranscriber.transcribe(writer.fileURL(path), locale: locale)
            do {
                let final: NoteMeta
                switch outcome {
                case .text(let t):
                    final = try meta(t, nil)
                case .none(let reason, let code):
                    final = try meta(nil, reason)
                    CaptureEvents.record(.captureTranscriptFailed, ["note_id": id, "reason": code])
                }
                try writer.apply(.addNote(final))
                CaptureEvents.record(.captureNoteSaved, [
                    "note_id": id, "duration_s": "\(final.durationS)",
                    "has_transcript": final.transcript == nil ? "false" : "true",
                ])
                recorder.status = final.transcript == nil
                    ? "\(name) saved. The words couldn't be written out; the recording is kept."
                    : "\(name) saved with its text."
                onSaved(final)
            } catch {
                recorder.status = "\(name) saved. Its text couldn't be saved; the recording is kept."
            }
        }
    }
}
#endif
