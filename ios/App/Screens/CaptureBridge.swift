import CaptureCore
import CaptureModels
import SwiftUI
import VisitFlow

// LEAD: the ONLY file in Screens that names Agent B's capture views (ios/App/Capture). Names and labels are from the
// task brief: RoomScanScreen, PhotoCaptureView, VoiceNoteButton, FeetInchesField, InchesField, PhotoContext,
// NoteContext. The closures' argument counts are a guess (one argument for onSaved, none for onDone); fix here.
// Screens find what was saved by comparing the draft's photo / note IDs before and after, so the closures' argument
// types don't matter.

/// "Take photo" button: opens the camera with the right tags, then reports the new photo IDs. The camera itself is
/// held by the screen around it (CameraHost), not by this button.
struct TakePhotoButton: View {
    let vm: VisitViewModel
    var title = "Take photo"
    var roomID: String? = nil
    var checklistItemIDs: [String] = []
    var elementIDs: [String] = []
    var wallID: String? = nil
    var onNewPhotos: ([String]) -> Void = { _ in }
    @Environment(\.openCamera) private var openCamera

    var body: some View {
        Button {
            openCamera(CameraRequest(roomID: roomID, checklistItemIDs: checklistItemIDs, elementIDs: elementIDs,
                                     wallID: wallID, onNewPhotos: onNewPhotos))
        } label: { Label(title, systemImage: "camera").frame(minHeight: 44) }
        .disabled(vm.isSealed)
    }
}

/// Hold-to-talk voice note (Agent B), tied to the room, photo and checklist item in view.
struct VoiceNote: View {
    let vm: VisitViewModel
    var roomID: String? = nil
    var photoID: String? = nil
    var checklistItemID: String? = nil
    /// Shown to the right of a small microphone button (the step's bottom bar); nil = the full-width button.
    var trailing: AnyView? = nil
    var onNewNotes: ([String]) -> Void = { _ in }
    @State private var before: Set<String> = []

    var body: some View {
        VoiceNoteButton(writer: vm.writer, engineerID: vm.engineerID,
                        context: NoteContext(roomID: roomID, photoID: photoID, checklistItemID: checklistItemID),
                        trailing: trailing,
                        onSaved: { _ in onNewNotes(vm.newNoteIDs(since: before)) })
            .disabled(vm.isSealed)
            .onAppear { before = Set(vm.draft.notes.map(\.id)) }
            .onChange(of: vm.draft.notes.count) { before = Set(vm.draft.notes.map(\.id)) }
    }
}

/// Feet-and-inches entry (Agent B's keypad field).
struct FeetEntry: View {
    let label: String
    @Binding var value: Double?
    var body: some View { FeetInchesField(label, value: $value) }
}

/// Inches entry (Agent B's field).
struct InchesEntry: View {
    let label: String
    @Binding var value: Double?
    var body: some View { InchesField(label, value: $value) }
}

// MARK: v2 (Agent B, V-B8): 3D scans and video. NEEDS DEVICE TEST.

/// Whether this device can make mesh scans and video with position (LiDAR scene reconstruction).
enum Scans3DSupport {
    static var isSupported: Bool {
        #if DEBUG
        if AppDependencies.screenshotMode { return true }  // pictures of the step on a simulator (no LiDAR there)
        #endif
        #if canImport(ARKit)
        return MeshScanAdapter.isSupported
        #else
        return false
        #endif
    }
}
