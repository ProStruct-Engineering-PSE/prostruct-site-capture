import CaptureModels
import Foundation

/// The voice note button's rules, kept here so they are tested on Linux (the button itself is SwiftUI, in the app).
///
/// Spec: "Voice notes: hold a button and talk". Hold to talk is the main way: the recording runs while the finger is
/// down and is saved when it lets go. A short tap still starts a recording and a second tap stops and saves it, for
/// people who prefer it (gloves, a long note, VoiceOver). Decision D-SPEC-1 in docs/DECISIONS.md.
public enum VoiceNotePress {
    /// A press at least this long is "hold to talk": letting go stops and saves. A shorter one is a tap.
    public static let holdSeconds: TimeInterval = 0.6

    public enum Action: Equatable, Sendable { case start, stop, none }

    /// Finger down. Not recording: start at once (hold to talk needs no wait). Recording (started by a tap): this touch
    /// is the "stop" tap, done when the finger lifts.
    public static func pressDown(recording: Bool) -> (action: Action, stopOnRelease: Bool) {
        recording ? (.none, true) : (.start, false)
    }

    /// Finger up. A hold, or the second tap, stops and saves. A short first tap leaves the recording running.
    public static func release(heldSeconds: TimeInterval, stopOnRelease: Bool) -> Action {
        stopOnRelease || heldSeconds >= holdSeconds ? .stop : .none
    }

    public static let idleTitle = "Hold to talk"
    public static let idleSubtitle = "Or tap to start, tap again to stop"

    /// Shown under the timer while recording: `held` = the finger is still down.
    public static func recordingHint(held: Bool) -> String { held ? "Let go to save" : "Tap to stop and save" }

    public static func accessibilityLabel(recording: Bool) -> String {
        recording ? "Stop and save voice note" : "Voice note: hold to talk, or tap to start and stop"
    }

    public static func accessibilityHint(recording: Bool) -> String {
        recording ? "Double-tap to stop and save."
            : "Touch and hold to record while you hold, let go to save. Or double-tap to start, double-tap again to stop and save."
    }
}

/// What a voice note is tied to. Spec: "Each note is tied to the room and the active photo or scan."
/// The screen's own room or photo always wins. Otherwise the photo taken in the last `activeWindow` seconds is the
/// active one: the note gets its room and photo. A photo of another room than the screen's is never used.
/// (The active scan is tied through the note's scan pose in the shared scan frame, v2.)
public enum NoteTie {
    /// How long after a photo a note is still "about" it.
    public static let activeWindow: TimeInterval = 3 * 60

    public static func resolve(roomID: String?, photoID: String?, photos: [PhotoMeta], now: Date)
        -> (roomID: String?, photoID: String?) {
        if photoID != nil { return (roomID ?? photos.first { $0.id == photoID }?.roomID, photoID) }
        let recent = photos
            .compactMap { p -> (PhotoMeta, Date)? in Timestamps.date(p.takenAt).map { (p, $0) } }
            .filter { now.timeIntervalSince($0.1) >= 0 && now.timeIntervalSince($0.1) <= activeWindow }
            .max { $0.1 < $1.1 }?.0
        guard let recent else { return (roomID, nil) }
        if let roomID { return (roomID, recent.roomID == roomID ? recent.id : nil) }
        return (recent.roomID, recent.id)
    }
}
