import AVFoundation
import CaptureModels
import Observation
import SwiftUI
import UIKit
import VisitFlow

// UX-S1: photos as thumbnails and voice notes you can play, each with Delete (asked first, showing where it is
// used). NEEDS DEVICE TEST: thumbnails from real photos, audio playback.

/// Thumbnails of some photos and rows for some voice notes. `onRemoved` is told about each one deleted, so the
/// form holding the IDs drops them too.
struct MediaStrip: View {
    let vm: VisitViewModel
    let photoIDs: [String]
    var noteIDs: [String] = []
    var onRemoved: (String) -> Void = { _ in }
    @State private var opened: MediaRef?
    /// The viewer of the nearest camera host (Presenter.swift): the photo opens from there, not from this row.
    @Environment(\.openPhoto) private var openPhoto

    var body: some View {
        let photos = photoIDs.filter { id in vm.draft.photos.contains { $0.id == id } }
        let notes = noteIDs.filter { id in vm.draft.notes.contains { $0.id == id } }
        if !photos.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(photos, id: \.self) { id in
                        Button {
                            if let open = openPhoto.open { open(PhotoRequest(id: id) { onRemoved(id) }) } else { opened = MediaRef(id: id) }
                        } label: { PhotoThumb(vm: vm, photoID: id, size: 76) }
                            .buttonStyle(.plain)
                            .accessibilityLabel("\(DisplayNames.photo(id)). Open to view or delete")
                    }
                }
                .padding(.vertical, 4)
            }
            // Only where no camera host is above (none today): every form and the pin sheet have one.
            .sheet(item: $opened) { ref in
                PhotoDetailSheet(vm: vm, photoID: ref.id) { onRemoved(ref.id) }
            }
        }
        ForEach(notes, id: \.self) { id in
            NoteRow(vm: vm, noteID: id) { onRemoved(id) }
        }
    }
}

struct MediaRef: Identifiable {
    let id: String
}

/// One photo, small, loaded off the main thread.
struct PhotoThumb: View {
    let vm: VisitViewModel
    let photoID: String
    var size: CGFloat = 76
    @State private var image: UIImage?

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Group {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Brand.tintPanel.overlay { Image(systemName: "photo").foregroundStyle(.secondary) }
                }
            }
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: Brand.cornerRadius))
            Text(DisplayNames.photo(photoID))
                .font(.footnote.weight(.semibold))
                .padding(.horizontal, 4)
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 4))
                .padding(4)
        }
        .task(id: photoID) {
            guard let meta = vm.draft.photos.first(where: { $0.id == photoID }) else { return }
            let url = vm.writer.fileURL(meta.file)
            let side = size * 3
            image = await Task.detached(priority: .utility) {
                UIImage(contentsOfFile: url.path)?.preparingThumbnail(of: CGSize(width: side, height: side))
            }.value
        }
    }
}

/// A photo full size, where it is used, and Delete.
struct PhotoDetailSheet: View {
    let vm: VisitViewModel
    let photoID: String
    var onRemoved: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @State private var image: UIImage?
    @State private var confirmDelete = false
    @State private var problem: String?

    /// Written out: the private state above would make the built-in initializer private to this file, and the sheet
    /// also opens from Presenter.swift's host.
    init(vm: VisitViewModel, photoID: String, onRemoved: @escaping () -> Void = {}) {
        self.vm = vm; self.photoID = photoID; self.onRemoved = onRemoved
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Group {
                        if let image { Image(uiImage: image).resizable().scaledToFit() } else { ProgressView() }
                    }
                    .frame(maxWidth: .infinity, minHeight: 200)
                }
                let uses = Removal.uses(ofMedia: photoID, in: vm.draft)
                Section("Used in") {
                    if uses.isEmpty { Text("Not used anywhere yet.").foregroundStyle(.secondary) }
                    ForEach(uses, id: \.self) { Text($0) }
                }
                if !vm.isSealed {
                    Section {
                        Button(role: .destructive) { confirmDelete = true } label: {
                            Label("Delete this photo", systemImage: "trash").frame(minHeight: 44)
                        }
                    }
                }
            }
            .navigationTitle(DisplayNames.photo(photoID))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .confirmationDialog("Delete \(DisplayNames.photo(photoID))?", isPresented: $confirmDelete,
                                titleVisibility: .visible) {
                Button("Delete photo", role: .destructive) {
                    if let p = vm.removeMedia(photoID) { problem = p } else { onRemoved(); dismiss() }
                }
                Button("Keep it", role: .cancel) {}
            } message: { Text(Removal.confirmMessage(ofMedia: photoID, in: vm.draft)) }
            .alert("Can't delete", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                Button("OK", role: .cancel) { problem = nil }
            } message: { Text(problem ?? "") }
        }
        .task {
            guard let meta = vm.draft.photos.first(where: { $0.id == photoID }) else { return }
            let url = vm.writer.fileURL(meta.file)
            image = await Task.detached(priority: .userInitiated) { UIImage(contentsOfFile: url.path) }.value
        }
    }
}

/// Plays one voice note at a time (AVAudioPlayer on the saved .m4a).
@MainActor
@Observable
final class NotePlayer: NSObject, AVAudioPlayerDelegate {
    static let shared = NotePlayer()
    private(set) var playingID: String?
    @ObservationIgnored private var player: AVAudioPlayer?

    func toggle(_ id: String, url: URL) {
        if playingID == id { stop(); return }
        stop()
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
            try AVAudioSession.sharedInstance().setActive(true)
            let p = try AVAudioPlayer(contentsOf: url)
            p.delegate = self
            p.play()
            player = p
            playingID = id
        } catch {
            playingID = nil
        }
    }

    func stop() {
        player?.stop()
        player = nil
        playingID = nil
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in self.stop() }
    }
}

/// A voice note: play / stop, its transcript if any, and Delete.
struct NoteRow: View {
    let vm: VisitViewModel
    let noteID: String
    var onRemoved: () -> Void = {}
    @State private var confirmDelete = false
    @State private var problem: String?
    @MainActor private var player: NotePlayer { NotePlayer.shared }

    var body: some View {
        let note = vm.draft.notes.first { $0.id == noteID }
        HStack(spacing: 12) {
            Button {
                if let n = note { player.toggle(noteID, url: vm.writer.fileURL(n.audioFile)) }
            } label: {
                Image(systemName: player.playingID == noteID ? "stop.circle.fill" : "play.circle.fill")
                    .font(.title)
                    .frame(minWidth: 44, minHeight: 44)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(player.playingID == noteID ? "Stop" : "Play \(DisplayNames.note(noteID, in: vm.draft))")
            VStack(alignment: .leading, spacing: 2) {
                Text(DisplayNames.note(noteID, in: vm.draft))
                if let t = note?.transcript, !t.isEmpty {
                    Text(t).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            Spacer()
            if !vm.isSealed {
                Button(role: .destructive) { confirmDelete = true } label: {
                    Image(systemName: "trash").frame(minWidth: 44, minHeight: 44)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Delete \(DisplayNames.note(noteID, in: vm.draft))")
            }
        }
        .confirmationDialog("Delete \(DisplayNames.note(noteID, in: vm.draft))?", isPresented: $confirmDelete,
                            titleVisibility: .visible) {
            Button("Delete voice note", role: .destructive) {
                if player.playingID == noteID { player.stop() }
                if let p = vm.removeMedia(noteID) { problem = p } else { onRemoved() }
            }
            Button("Keep it", role: .cancel) {}
        } message: { Text(Removal.confirmMessage(ofMedia: noteID, in: vm.draft)) }
        .alert("Can't delete", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK", role: .cancel) { problem = nil }
        } message: { Text(problem ?? "") }
    }
}

/// Every photo and voice note of the visit, to look through and delete ones taken by mistake.
struct MediaLibrarySheet: View {
    let vm: VisitViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var opened: MediaRef?
    private let columns = [GridItem(.adaptive(minimum: 100), spacing: 8)]

    var body: some View {
        NavigationStack {
            List {
                Section("Photos (\(vm.draft.photos.count))") {
                    if vm.draft.photos.isEmpty {
                        Text("No photos yet. Take them from each step.").foregroundStyle(.secondary)
                    } else {
                        LazyVGrid(columns: columns, spacing: 8) {
                            ForEach(vm.draft.photos, id: \.id) { p in
                                Button { opened = MediaRef(id: p.id) } label: { PhotoThumb(vm: vm, photoID: p.id, size: 100) }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("\(DisplayNames.photo(p.id)). Open to view or delete")
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
                Section("Voice notes (\(vm.draft.notes.count))") {
                    if vm.draft.notes.isEmpty {
                        Text("No voice notes yet. Hold the voice note button at the bottom of any step to record one.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(vm.draft.notes, id: \.id) { n in NoteRow(vm: vm, noteID: n.id) }
                }
            }
            .navigationTitle("Photos and voice notes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            // Only where no camera host is above (none today): every form and the pin sheet have one.
            .sheet(item: $opened) { ref in PhotoDetailSheet(vm: vm, photoID: ref.id) }
        }
        .onDisappear { NotePlayer.shared.stop() }
    }
}
