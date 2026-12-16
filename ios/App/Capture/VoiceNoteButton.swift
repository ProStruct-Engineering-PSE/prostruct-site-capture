#if os(iOS)
import AVFoundation
import Capture3D
import CaptureModels
import FloorPlan
import Speech
import SwiftUI

// B-07: hold-to-talk voice notes. NEEDS DEVICE TEST: microphone, recording quality, on-device speech recognition.
//
// Hold: record AAC (.m4a) to a temp file. Release: move it into the visit (notes/NOTE_nnn.m4a), save the note with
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
    @Published var status: String?
    private var recorder: AVAudioRecorder?
    private var tempURL: URL?
    private var startedAt = Date()
    /// The button is held. Checked again after the permission prompt, so a quick tap never leaves the mic on.
    private var held = false


    func begin() async {
        held = true
        guard !recording else { return }
        guard await AVAudioApplication.requestRecordPermission() else {
            status = "Microphone permission is off. Turn it on in Settings to record notes."
            return
        }
        guard held else { return }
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
            recorder = r; tempURL = url; startedAt = Date(); recording = true; status = "Recording… release to save"
        } catch {
            status = "Couldn't start recording."
        }
    }

    /// Stop, then check the finished file (A1): its own length, not the recorder clock, and whether it holds any sound.
    /// Returns the temp file and the file's length, or nil (with `status` saying why) when it must not be saved.
    func end() -> (URL, Double)? {
        held = false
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

/// Hold to talk. On release the note is saved in the visit and `onSaved` gets its tags (again once the transcript is
/// ready).
public struct VoiceNoteButton: View {
    private let writer: VisitWriter
    private let engineerID: String
    private let context: NoteContext
    private let onSaved: (NoteMeta) -> Void
    @StateObject private var recorder = VoiceNoteRecorder()
    @GestureState private var pressing = false
    /// v2: the iPad's pose when recording started (ARSessionHub), and whether one was asked for.
    @State private var startPose: ScanPose?

    public init(writer: VisitWriter, engineerID: String, context: NoteContext, onSaved: @escaping (NoteMeta) -> Void) {
        self.writer = writer; self.engineerID = engineerID; self.context = context; self.onSaved = onSaved
    }

    public var body: some View {
        VStack(spacing: 6) {
            Label(recorder.recording ? "Recording…" : "Hold to talk",
                  systemImage: recorder.recording ? "waveform.circle.fill" : "mic.circle.fill")
                .font(.title2)
                .padding(.horizontal, 18).padding(.vertical, 12)
                .background(recorder.recording ? Color.red.opacity(0.85) : Color.accentColor,
                            in: Capsule())
                .foregroundStyle(.white)
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .updating($pressing) { _, state, _ in state = true }
                )
                .onChange(of: pressing) { _, isDown in
                    if isDown {
                        // v2: scan_pose at record start (the hub's session, or a running RoomPlan scan's frame).
                        startPose = ARSessionHub.shared.currentPose()
                            ?? ActiveScan.shared.currentScanPose(draft: writer.draft)
                        Task { await recorder.begin() }
                    } else { stopAndSave() }
                }
                .accessibilityLabel("Voice note. Hold to record, release to save.")
                .accessibilityIdentifier("voice-note")
            ScreenCaptureBanner(area: "voice_note")
            if let s = recorder.status { Text(s).font(.footnote).foregroundStyle(.secondary) }
        }
    }

    private func stopAndSave() {
        guard let (url, duration) = recorder.end() else { return }
        let id = CaptureMeta.nextNoteID(in: writer.draft, fileExists: { FileManager.default.fileExists(atPath: writer.fileURL($0).path) })
        let path = PackageFormat.noteAudio(id)
        let locale = Locale.current
        let localeID = locale.identifier.replacingOccurrences(of: "_", with: "-")
        let recordedAt = CaptureClock.now()
        // v2: scan_pose + position (or both null with the reason in a visit with scan frames; nil = v0.1 note).
        let inRoomScan = ActiveScan.shared.arSession != nil
        let v2 = ScanFrames.v2Position(pose: startPose, draft: writer.draft,
                                       reason: inRoomScan ? ScanFrames.roomScanReason : V2Records.noARSessionReason)
        func meta(_ transcript: String?, _ reason: String?) throws -> NoteMeta {
            try CaptureMeta.note(id: id, recordedAt: recordedAt, recordedBy: engineerID, durationS: duration,
                                         roomID: context.roomID, photoID: context.photoID,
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
            recorder.status = "Saved \(id). Transcribing on this device…"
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
                recorder.status = final.transcript == nil ? "Saved \(id) (no transcript)." : "Saved \(id)."
                onSaved(final)
            } catch {
                recorder.status = "Saved \(id); the transcript couldn't be saved."
            }
        }
    }
}
#endif
