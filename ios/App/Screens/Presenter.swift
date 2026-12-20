import CaptureModels
import SwiftUI
import VisitFlow

// Every form, the camera and the room scan open from ONE fixed place (VisitScreen, or the form that is open), never
// from a row of a list. A sheet attached to a list row closes by itself when iOS redraws the row, and everything
// typed in it is gone (found on the first iPhone test of the new screens, 2026-12-17).

/// What is open on top of the visit.
enum VisitSheet: Identifiable {
    case form(EditTarget)
    case skip(title: String, items: [ChecklistEntry])
    case skipQuestion(String)
    case walls
    case media
    case link
    /// Change the visit type (full, structure only, check drawings).
    case mode

    var id: String {
        switch self {
        case .form(let t): return "form-\(t.id)"
        case .skip(let title, _): return "skip-\(title)"
        case .skipQuestion(let key): return "skipq-\(key)"
        case .walls: return "walls"
        case .media: return "media"
        case .link: return "link"
        case .mode: return "mode"
        }
    }
}

/// A photo to take, with its tags, and who wants to know about the new photos.
struct CameraRequest: Identifiable {
    let id = UUID()
    var roomID: String?
    var checklistItemIDs: [String] = []
    var elementIDs: [String] = []
    var wallID: String?
    var before: Set<String> = []
    var onNewPhotos: ([String]) -> Void = { _ in }
}

struct OpenCamera {
    var open: (CameraRequest) -> Void = { _ in }
    func callAsFunction(_ r: CameraRequest) { open(r) }
}

private struct OpenCameraKey: EnvironmentKey { static let defaultValue = OpenCamera() }

extension EnvironmentValues {
    var openCamera: OpenCamera {
        get { self[OpenCameraKey.self] }
        set { self[OpenCameraKey.self] = newValue }
    }
}

/// A photo to show full size (with Delete), from a strip of thumbnails inside a form row. The sheet opens from the
/// camera's host (a fixed place: VisitScreen, a form, the pin sheet), never from the row (round 3 review).
struct PhotoRequest: Identifiable {
    let id: String
    var onRemoved: () -> Void = {}
}

struct OpenPhoto {
    /// Nil when nothing hosts the viewer (the strip then opens it itself).
    var open: ((PhotoRequest) -> Void)?
}

private struct OpenPhotoKey: EnvironmentKey { static let defaultValue = OpenPhoto() }

extension EnvironmentValues {
    var openPhoto: OpenPhoto {
        get { self[OpenPhotoKey.self] }
        set { self[OpenPhotoKey.self] = newValue }
    }
}

/// Holds the camera, and the full-size photo viewer, for everything inside it.
struct CameraHost: ViewModifier {
    let vm: VisitViewModel
    @State private var request: CameraRequest?
    @State private var photo: PhotoRequest?
    @State private var last: CameraRequest?
    @State private var blocked: String?

    func body(content: Content) -> some View {
        content
            .environment(\.openCamera, OpenCamera { r in
                if let why = vm.storageBlock(.photo) { blocked = why; return }
                var r = r
                r.before = Set(vm.draft.photos.map(\.id))
                last = r
                request = r
            })
            .environment(\.openPhoto, OpenPhoto { photo = $0 })
            .sheet(item: $photo) { p in
                PhotoDetailSheet(vm: vm, photoID: p.id) { p.onRemoved() }
            }
            .fullScreenCover(item: $request, onDismiss: {
                if let l = last { l.onNewPhotos(vm.newPhotoIDs(since: l.before)) }
                last = nil
            }) { r in
                PhotoCaptureView(writer: vm.writer, engineerID: vm.engineerID,
                                 context: PhotoContext(roomID: r.roomID, checklistItemIDs: r.checklistItemIDs,
                                                       elementIDs: r.elementIDs, wallID: r.wallID),
                                 onSaved: { _ in }, onDone: { request = nil })
            }
            .alert("Not enough space", isPresented: Binding(get: { blocked != nil }, set: { if !$0 { blocked = nil } })) {
                Button("OK", role: .cancel) { blocked = nil }
            } message: { Text(blocked ?? "") }
    }
}

extension View {
    func cameraHost(_ vm: VisitViewModel) -> some View { modifier(CameraHost(vm: vm)) }
}

/// What to scan or record, as a full-screen cover.
enum ScanRequest: Identifiable {
    case room(FloorID)
    /// v2: LiDAR mesh scan, video with position, and placing a saved scan in the building.
    case mesh(MeshKind)
    case video
    case place(frameID: String)

    var id: String {
        switch self {
        case .room(let f): return "room-\(f.rawValue)"
        case .mesh(let k): return "mesh-\(k.rawValue)"
        case .video: return "video"
        case .place(let f): return "place-\(f)"
        }
    }
}

struct ScanCover: View {
    let vm: VisitViewModel
    let request: ScanRequest

    var body: some View {
        let done = { vm.scanning = nil }
        switch request {
        case .room(let floor):
            RoomScanScreen(writer: vm.writer, buildingID: vm.buildingID, floor: floor, engineerID: vm.engineerID, onDone: done)
        #if canImport(ARKit)
        case .mesh(let kind): MeshScanScreen(writer: vm.writer, kind: kind, engineerID: vm.engineerID, onDone: done)
        case .video: VideoRecorderScreen(writer: vm.writer, engineerID: vm.engineerID, onDone: done)
        case .place(let frame): PlaceInBuildingScreen(writer: vm.writer, frameID: frame, onDone: done)
        #else
        default: Text(ErrorCode.captureNotSupported.userMessage)
        #endif
        }
    }
}

/// A downloaded drawing open for pins, as a full-screen cover (check-existing-drawings visits). The pin sheet opens
/// from that screen (DrawingPinViews.swift), never from a row.
struct DrawingRequest: Identifiable {
    let file: CachedFile
    let url: URL
    var id: String { file.fileID }
}

extension EditTarget {
    /// The form that edits a saved record.
    @MainActor static func record(_ id: String, in d: VisitDraft) -> EditTarget? {
        let fp = d.floorplan, s = d.structure, site = d.site
        if let r = fp.buildings.first(where: { $0.id == id }) { return .building(r) }
        if let r = fp.wallTypes.first(where: { $0.id == id }) { return .wallType(r) }
        if let r = fp.walls.first(where: { $0.id == id }) { return .wall(r) }
        if let r = fp.openings.first(where: { $0.id == id }) { return .opening(r.values.kind, r.values.wallID, r) }
        if let r = fp.rooms.first(where: { $0.id == id }) { return .room(r) }
        if let r = s.members.first(where: { $0.id == id }) { return .member(r.values.type, r.values.floorID, r) }
        if let r = s.foundations.first(where: { $0.id == id }) { return .foundation(r) }
        if let r = s.sheathing.first(where: { $0.id == id }) { return .sheathing(r) }
        if let r = s.hardware.first(where: { $0.id == id }) { return .hardware(r.values.kind, r) }
        if let r = s.chimneys.first(where: { $0.id == id }) { return .chimney(r) }
        if let r = s.roofing.first(where: { $0.id == id }) { return .roofing(r) }
        if let r = s.postSupports.first(where: { $0.id == id }) { return .postSupport(r) }
        if let r = site.groundSlopes.first(where: { $0.id == id }) { return .groundSlope(r) }
        if let r = site.propertyLines.first(where: { $0.id == id }) { return .propertyLine(r.values.side, r) }
        if let r = site.nearbyStructures.first(where: { $0.id == id }) { return .nearby(r) }
        if let r = d.measurements.measurements.first(where: { $0.id == id }) { return .measurement(r.values.kind, r) }
        return nil
    }
}

/// "Can't do this": pick a reason with one tap, or write one.
struct SkipSheet: View {
    let vm: VisitViewModel
    let title: String
    let items: [ChecklistEntry]
    /// An office question: the reason is sent back as its answer.
    var question: String? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var own = ""
    @State private var problem: String?

    var body: some View {
        let first = items.first
        let presets = first.map { ReviewModel.Row(item: $0, state: .missing, captureCount: 0).reasonPresets } ?? CantCheckRest.reasons
        NavigationStack {
            Form {
                Section {
                    ForEach(presets, id: \.self) { p in
                        Button { close(p) } label: {
                            Text(p).foregroundStyle(.primary).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        }
                    }
                } header: { Text("Why can't you do this?") } footer: {
                    if items.count > 1 {
                        Text("This covers: " + items.map(StepTasks.shortTitle).joined(separator: ", ") + ".")
                    }
                }
                Section {
                    TextField("Another reason", text: $own, axis: .vertical).frame(minHeight: 44)
                    if let problem { Text(problem).font(.callout).foregroundStyle(Brand.error) }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { close(own) }.bold().disabled(own.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func close(_ reason: String) {
        let problems = vm.run {
            if let question, let q = vm.draft.questions?.siteVisitQuestions.first(where: { $0.key == question }) {
                var m = QuestionFormModel(question: q, existing: vm.draft.answers.first { $0.key == question })
                m.wholeNull = true; m.noChoiceFits = false; m.wholeNullReason = reason
                if m.photos.isEmpty { m.photoNullReason = reason }
                try QuestionSaver(writer: vm.writer, recorder: vm.deps.answerRecorder, engineerID: vm.engineerID,
                                  log: vm.deps.log).save(&m)
            }
            for i in items {
                // Arriving without GPS is saved with its reason (never a guessed position).
                if i.id == Arrive.gpsItem, vm.draft.arrivalGPS == nil {
                    try Arrive.record(vm.writer, fix: nil, reason: reason, now: Date())
                } else {
                    try ReviewModel.close(i.id, reason: reason, writer: vm.writer)
                }
            }
        }
        if let p = problems.first { problem = p } else { dismiss() }
    }
}

/// Give walls a type: all outside or inside walls at once, then the few that differ.
struct WallsSheet: View {
    let vm: VisitViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var editing: EditTarget?

    var body: some View {
        let fp = vm.draft.floorplan
        NavigationStack {
            Form {
                if !fp.wallTypes.isEmpty, !vm.isSealed {
                    Section { WallBulkMenu(vm: vm) } footer: {
                        Text("Then open any wall below that is different.")
                    }
                }
                ForEach(WallBulk.groups(vm.draft)) { g in
                    Section(g.title) {
                        ForEach(g.wallIDs, id: \.self) { id in
                            if let w = fp.walls.first(where: { $0.id == id }) {
                                RecordRow(title: DisplayNames.wallPlace(w, in: vm.draft) + ", " + Units.feetInches(w.values.lengthFt),
                                          detail: detail(w), attention: !WallAssignment.isAssigned(w)) { editing = .wall(w) }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Walls")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.bold() } }
        }
        .sheet(item: $editing) { FormRouter(vm: vm, target: $0) }
    }

    private func detail(_ w: Record<WallValues>) -> String {
        var parts = [w.values.side.label, WallBulk.typeText(w, in: vm.draft)]
        if w.values.status == .toBeRemoved { parts.append("to be removed") }
        if w.values.bearing == true { parts.append("bearing") }
        return parts.joined(separator: " · ")
    }
}
