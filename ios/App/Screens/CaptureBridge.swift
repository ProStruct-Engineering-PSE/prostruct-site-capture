import CaptureCore
import CaptureModels
import SwiftUI
import VisitFlow

// LEAD: the ONLY file in Screens that names Agent B's capture views (ios/App/Capture). Names and labels are from the
// task brief: RoomScanScreen, PhotoCaptureView, VoiceNoteButton, FeetInchesField, InchesField, PhotoContext,
// NoteContext. The closures' argument counts are a guess (one argument for onSaved, none for onDone); fix here.
// Screens find what was saved by comparing the draft's photo / note IDs before and after, so the closures' argument
// types don't matter.

/// "Take photo" button: opens Agent B's camera with the right tags, then reports the new photo IDs.
struct TakePhotoButton: View {
    let vm: VisitViewModel
    var title = "Take photo"
    var roomID: String? = nil
    var checklistItemIDs: [String] = []
    var elementIDs: [String] = []
    var wallID: String? = nil
    var onNewPhotos: ([String]) -> Void = { _ in }
    @State private var showing = false
    @State private var before: Set<String> = []
    @State private var blocked: String?

    var body: some View {
        Button {
            if let why = vm.storageBlock(.photo) { blocked = why; return }
            before = Set(vm.draft.photos.map(\.id))
            showing = true
        } label: { Label(title, systemImage: "camera").frame(minHeight: 44) }
        .disabled(vm.isSealed)
        .alert("Not enough space", isPresented: Binding(get: { blocked != nil }, set: { if !$0 { blocked = nil } })) {
            Button("OK", role: .cancel) { blocked = nil }
        } message: { Text(blocked ?? "") }
        .fullScreenCover(isPresented: $showing, onDismiss: { onNewPhotos(vm.newPhotoIDs(since: before)) }) {
            PhotoCaptureView(writer: vm.writer, engineerID: vm.engineerID,
                             context: PhotoContext(roomID: roomID, checklistItemIDs: checklistItemIDs,
                                                   elementIDs: elementIDs, wallID: wallID),
                             onSaved: { _ in }, onDone: { showing = false })
        }
    }
}

/// Hold-to-talk voice note (Agent B), tied to the room, photo and checklist item in view.
struct VoiceNote: View {
    let vm: VisitViewModel
    var roomID: String? = nil
    var photoID: String? = nil
    var checklistItemID: String? = nil
    var onNewNotes: ([String]) -> Void = { _ in }
    @State private var before: Set<String> = []

    var body: some View {
        VoiceNoteButton(writer: vm.writer, engineerID: vm.engineerID,
                        context: NoteContext(roomID: roomID, photoID: photoID, checklistItemID: checklistItemID),
                        onSaved: { _ in onNewNotes(vm.newNoteIDs(since: before)) })
            .disabled(vm.isSealed)
            .onAppear { before = Set(vm.draft.notes.map(\.id)) }
            .onChange(of: vm.draft.notes.count) { before = Set(vm.draft.notes.map(\.id)) }
    }
}

/// RoomPlan scan of one room (Agent B). NEEDS DEVICE TEST.
struct RoomScanLauncher: View {
    let vm: VisitViewModel
    let floor: FloorID
    @State private var showing = false
    @State private var blocked: String?

    var body: some View {
        Button {
            if let why = vm.storageBlock(.scan) { blocked = why; return }
            showing = true
        } label: { Label("Scan a room", systemImage: "camera.metering.matrix").frame(maxWidth: .infinity, minHeight: 44) }
            .buttonStyle(.borderedProminent)
            .disabled(vm.isSealed || vm.buildingID.isEmpty)
            .alert("Not enough space", isPresented: Binding(get: { blocked != nil }, set: { if !$0 { blocked = nil } })) {
                Button("OK", role: .cancel) { blocked = nil }
            } message: { Text(blocked ?? "") }
            .fullScreenCover(isPresented: $showing, onDismiss: { vm.refresh() }) {
                RoomScanScreen(writer: vm.writer, buildingID: vm.buildingID, floor: floor, engineerID: vm.engineerID,
                               onDone: { showing = false })
            }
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
        #if canImport(ARKit)
        return MeshScanAdapter.isSupported
        #else
        return false
        #endif
    }
}

/// "Scan exterior" / "Scan attic" / "Scan crawl space" / "Scan other area": opens the mesh scan screen.
struct MeshScanLauncher: View {
    let vm: VisitViewModel
    let kind: MeshKind
    @State private var showing = false

    var body: some View {
        Button { showing = true } label: { Label(MeshKindText.button(kind), systemImage: "cube.transparent") }
            .disabled(vm.isSealed)
            .fullScreenCover(isPresented: $showing, onDismiss: { vm.refresh() }) {
                #if canImport(ARKit)
                MeshScanScreen(writer: vm.writer, kind: kind, engineerID: vm.engineerID, onDone: { showing = false })
                #else
                Text(ErrorCode.captureNotSupported.userMessage)
                #endif
            }
    }
}

/// "Record video": opens the video screen.
struct VideoRecorderLauncher: View {
    let vm: VisitViewModel
    @State private var showing = false

    var body: some View {
        Button { showing = true } label: { Label(Scans3DStepModel.recordVideoButton, systemImage: "video") }
            .disabled(vm.isSealed)
            .fullScreenCover(isPresented: $showing, onDismiss: { vm.refresh() }) {
                #if canImport(ARKit)
                VideoRecorderScreen(writer: vm.writer, engineerID: vm.engineerID, onDone: { showing = false })
                #else
                Text(ErrorCode.captureNotSupported.userMessage)
                #endif
            }
    }
}

/// "Place in building" on a saved scan's row: relocalise with that scan's world map, then reference points or skip.
struct PlaceInBuildingLauncher: View {
    let vm: VisitViewModel
    let frameID: String
    @State private var showing = false

    var body: some View {
        Button(Scans3DStepModel.placeButton) { showing = true }
            .buttonStyle(.bordered)
            .fullScreenCover(isPresented: $showing, onDismiss: { vm.refresh() }) {
                #if canImport(ARKit)
                PlaceInBuildingScreen(writer: vm.writer, frameID: frameID, onDone: { showing = false })
                #else
                Text(ErrorCode.captureNotSupported.userMessage)
                #endif
            }
    }
}
