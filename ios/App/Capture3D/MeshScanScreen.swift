#if os(iOS) && canImport(ARKit)
import ARKit
import Capture3D
import CaptureCore
import CaptureModels
import FloorPlan
import SwiftUI
import UIKit

// V-B2 (Agent B): the mesh scan screen (docs/V2_IMPLEMENTATION_BRIEF.md §5.2, docs/V2_ARCHITECTURE.md §5). NEEDS
// DEVICE TEST: everything on this screen (LiDAR mesh, range line, coverage map, auto-stop, USDZ/PLY files,
// placement). Only compiled on the macOS CI runner.
//
// Flow: open → (if the visit has a tied frame with a saved world map) "Finding earlier scan…" for up to 30 s →
// Start scan (MeshPolicy.canStart; a scan frame SF-n is opened) → live mesh, range line, coverage → Stop and save
// (PLY via PlyWriter, USDZ via ModelIO, both imported into the visit, then V2Records.meshMeta + journal addMesh) →
// Place in building sheet while the session still runs → Done (world map saved, session ended).
// Auto-stop and save on critical heat, low space, low battery, interruption or backgrounding (MeshPolicy).
// Property lines stay taped: the mesh is evidence only.

struct MeshScanScreen: View {
    @StateObject private var model: MeshScanModel
    @Environment(\.scenePhase) private var scenePhase
    private let onDone: () -> Void

    init(writer: VisitWriter, kind: MeshKind, engineerID: String, onDone: @escaping () -> Void) {
        _model = StateObject(wrappedValue: MeshScanModel(writer: writer, kind: kind, engineerID: engineerID))
        self.onDone = onDone
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScreenCaptureBanner(area: "mesh_scan").padding(.horizontal)
                content
            }
            .navigationTitle(MeshKindText.title(model.kind))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    if model.phase == .ready || model.phase == .finished || !model.supported {
                        Button("Done") { Task { await model.end(); onDone() } }
                    }
                }
            }
            .confirmationDialog("Discard this scan?", isPresented: $model.askDiscard, titleVisibility: .visible) {
                Button("Discard", role: .destructive) { model.discard() }
                Button("Keep scanning", role: .cancel) {}
            }
            .sheet(isPresented: $model.showTie) {
                FrameTieSheet(model: model.tie, onFinished: { model.showTie = false })
                    .presentationDetents([.medium, .large])
                    .presentationBackgroundInteraction(.enabled(upThrough: .medium))
                    .interactiveDismissDisabled()
            }
        }
        .onAppear { model.appear() }
        .onDisappear { model.disappear() }
        .onChange(of: scenePhase) { _, phase in model.scenePhaseChanged(phase) }
    }

    @ViewBuilder private var content: some View {
        if !model.supported {
            ContentUnavailableView("3D scans need LiDAR", systemImage: "camera.metering.unknown",
                                   description: Text(ErrorCode.captureNotSupported.userMessage))
        } else {
            ZStack {
                HubARView(hub: model.hub, onTap: { model.tie.tapped($0) })
                    .ignoresSafeArea(edges: .bottom)
                VStack(spacing: 8) {
                    chips
                    if model.isLarge { banner(CaptureText.largeScan, color: Brand.warning) }
                    if let m = model.message { banner(m, color: model.messageIsError ? Brand.error : Brand.accent) }
                    Spacer()
                    HStack(alignment: .bottom) {
                        guidance
                        Spacer()
                        CoverageMiniMap(grid: model.status.coverage)
                    }
                    buttons
                }
                .padding()
            }
        }
    }

    private var chips: some View {
        ViewThatFits(in: .horizontal) {
            HStack { chipViews }
            VStack(alignment: .leading) { chipViews }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var chipViews: some View {
        Chip(text: model.placementChip, systemImage: "mappin.and.ellipse")
        ForEach(model.warnings, id: \.self) { Chip(text: $0, systemImage: "exclamationmark.triangle.fill", tint: Brand.warning) }
        if let free = model.freeSpaceText { Chip(text: free, systemImage: "internaldrive") }
    }

    private var guidance: some View {
        VStack(alignment: .leading, spacing: 4) {
            if model.phase == .scanning || model.phase == .ready {
                Text(model.rangeText).font(.headline)
                if model.status.tracking != .normal { Text(CaptureText.movingSlowly).font(.headline).foregroundStyle(Brand.warning) }
            }
            if model.phase == .ready { Text(CaptureText.crashWarning).font(.caption) }
            if let p = model.lastPhoto { Text(p).font(.caption) }
        }
        .padding(8)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: Brand.cornerRadius))
    }

    private var buttons: some View {
        HStack(spacing: 12) {
            switch model.phase {
            case .ready, .finished:
                Button("Start scan") { model.startScan() }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.findingEarlier)
                if model.findingEarlier {
                    Text("Wait while the earlier scan is found (up to 30 s).").font(.caption)
                }
            case .scanning:
                Button("Stop and save") { Task { await model.stopAndSave(.stopped) } }
                    .buttonStyle(.borderedProminent)
                Button("Cancel", role: .destructive) { model.askDiscard = true }
                    .buttonStyle(.bordered)
                Button { model.takePhoto() } label: { Label("Take photo", systemImage: "camera") }
                    .buttonStyle(.bordered)
            case .saving:
                ProgressView("Saving the scan…")
            }
        }
        .controlSize(.large)
        .padding(10)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))
    }

    private func banner(_ text: String, color: Color) -> some View {
        Text(text).font(.callout.weight(.semibold)).foregroundStyle(.white).padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(color.opacity(0.9), in: RoundedRectangle(cornerRadius: Brand.cornerRadius))
    }
}

/// A small status capsule at the top of a capture screen.
struct Chip: View {
    let text: String
    var systemImage: String
    var tint: Color = .primary
    var body: some View {
        Label(text, systemImage: systemImage).font(.caption.weight(.semibold)).foregroundStyle(tint)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(.thinMaterial, in: Capsule())
    }
}

/// Plan-view coverage: scanned cells green, gaps orange, and how many gaps are left, in words (CoverageGrid).
struct CoverageMiniMap: View {
    let grid: CoverageGrid

    var body: some View {
        let covered = grid.covered
        let holes = grid.holes
        VStack(spacing: 4) {
            Canvas { ctx, size in
                let all = covered.union(holes)
                guard let minX = all.map(\.ix).min(), let maxX = all.map(\.ix).max(),
                      let minZ = all.map(\.iz).min(), let maxZ = all.map(\.iz).max() else { return }
                let cols = CGFloat(maxX - minX + 1), rows = CGFloat(maxZ - minZ + 1)
                let cell = min(size.width / cols, size.height / rows)
                func rect(_ c: GridCell) -> CGRect {
                    CGRect(x: CGFloat(c.ix - minX) * cell, y: CGFloat(c.iz - minZ) * cell, width: cell, height: cell)
                }
                for c in covered { ctx.fill(Path(rect(c)), with: .color(Brand.success)) }
                for c in holes { ctx.fill(Path(rect(c)), with: .color(Brand.warning)) }
            }
            .frame(width: 140, height: 140)
            .background(Color.black.opacity(0.4))
            Text("Green: scanned · Orange: gaps").font(.caption2)
            Text(holes.isEmpty ? (covered.isEmpty ? "Nothing scanned yet" : "No gaps seen")
                 : holes.count == 1 ? "1 gap to fill: walk over it" : "\(holes.count) gaps to fill: walk over them")
                .font(.caption.weight(.semibold))
        }
        .padding(6)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: Brand.cornerRadius))
        .accessibilityElement(children: .combine)
    }
}

@MainActor
final class MeshScanModel: ObservableObject {
    enum Phase { case ready, scanning, saving, finished }
    enum SaveProblem: Error { case empty }

    let writer: VisitWriter
    let kind: MeshKind
    let engineerID: String
    let hub = ARSessionHub.shared
    let monitor = CaptureConditionsMonitor()
    let tie: FrameTieModel
    private let adapter = MeshScanAdapter()
    private let policy = MeshPolicy()

    @Published var phase: Phase = .ready
    @Published var status = MeshLiveStatus()
    @Published var placementChip = CaptureText.notPlacedYet
    @Published var warnings: [String] = []
    @Published var freeSpaceText: String?
    @Published var message: String?
    @Published var messageIsError = false
    @Published var askDiscard = false
    @Published var showTie = false
    @Published var lastPhoto: String?
    @Published private(set) var findingEarlier = false
    let supported = MeshScanAdapter.isSupported

    private(set) var frameID: String?
    /// The tied frame this session relocalised into ("Placed: same place as SF-n").
    private var viaFrameID: String?
    private var candidate: String?
    private var startedAt = ""
    private var timer: Timer?
    private var ended = false

    init(writer: VisitWriter, kind: MeshKind, engineerID: String) {
        self.writer = writer
        self.kind = kind
        self.engineerID = engineerID
        tie = FrameTieModel(writer: writer)
    }

    var rangeText: String { RangeGuidance.hint(distanceM: status.distanceM).text }
    var isLarge: Bool { status.vertexCount > MeshSizeGuidance.askToStopAtVertices }

    func appear() {
        guard supported else {
            CaptureEvents.record(.captureMeshStopped, ["code": ErrorCode.captureNotSupported.rawValue])
            return
        }
        hub.visitFolder = V2Paths.visitFolder(writer)
        candidate = ScanFrames.relocalisationCandidate(writer: writer)
        let map = candidate.flatMap { hub.loadWorldMap(frameID: $0) }
        adapter.onStatus = { [weak self] s in self?.status = s }
        adapter.onInterrupted = { [weak self] in self?.monitor.setSessionInterrupted(true) }
        adapter.onInterruptionEnded = { [weak self] in self?.monitor.setSessionInterrupted(false) }
        adapter.onRelocalised = { [weak self] seconds in self?.relocalised(seconds) }
        adapter.onFailed = { [weak self] in
            self?.monitor.setSessionInterrupted(true)
        }
        startSession(map: map)
        monitor.onChange = { [weak self] c in self?.evaluate(c) }
        monitor.start()
    }

    private func startSession(map: ARWorldMap?) {
        adapter.attach(to: hub.begin(.mesh, initialWorldMap: map), watchRelocalisation: map != nil)
        hub.currentFrameID = frameID
        guard map != nil, let candidate else { findingEarlier = false; return }
        findingEarlier = true
        placementChip = CaptureText.findingEarlier
        CaptureEvents.record(.captureRelocaliseStarted, ["frame_id": candidate])
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.findingEarlier, self.adapter.relocalisationTimedOut else { return }
                self.relocaliseFailed()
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

    /// 30 s without relocalising: carry on in a fresh session (a session still looking for the old place never
    /// reaches normal tracking).
    private func relocaliseFailed() {
        timer?.invalidate()
        findingEarlier = false
        placementChip = CaptureText.notPlacedYet
        CaptureEvents.record(.captureRelocaliseFailed, ["frame_id": candidate ?? "",
                                                        "code": ErrorCode.relocaliseFailed.rawValue])
        adapter.stopWatchingRelocalisation()
        candidate = nil
        startSession(map: nil)
    }

    func startScan() {
        monitor.refresh()
        if let code = policy.canStart(monitor.conditions) {
            show(code.userMessage, error: true)
            return
        }
        if frameID == nil {
            do {
                let id = try ScanFrames.open(label: MeshKindText.title(kind), writer: writer)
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
        startedAt = CaptureClock.now()
        monitor.resetThermalMax()
        message = nil
        phase = .scanning
        CaptureEvents.record(.captureMeshStarted, ["frame_id": frameID ?? "", "kind": kind.rawValue])
    }

    private func evaluate(_ c: CaptureConditions) {
        freeSpaceText = CaptureText.freeSpace(c.freeBytes)
        switch policy.evaluate(c) {
        case .carryOn:
            warnings = []
        case .warn(let list):
            warnings = list.map(CaptureText.warning)
        case .finish(let reason, let code):
            guard phase == .scanning else { return }
            Task { await stopAndSave(reason, autoMessage: CaptureText.autoStop(reason, code)) }
        case .finishAndContinue:
            guard phase == .scanning else { return }
            Task { await stopAndSave(.segmentLimit) }
        }
    }

    /// Write the PLY and USDZ, journal the mesh record, then open the placement sheet.
    func stopAndSave(_ reason: CaptureEndReason, autoMessage: String? = nil) async {
        guard phase == .scanning, let frameID else { return }
        phase = .saving
        let id = V2IDs.nextMeshID(writer)
        let session = hub.session
        let adapter = self.adapter
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("mesh-\(UUID().uuidString)",
                                                                                isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        do {
            let files = try await Task.detached(priority: .userInitiated) {
                () throws -> (ply: (vertexCount: Int, faceCount: Int, bounds: MeshBounds), classified: Bool) in
                let chunks = adapter.finalChunks(from: session)
                guard !chunks.isEmpty else { throw SaveProblem.empty }
                try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
                let ply = try PlyWriter.write(chunks, frameID: frameID, to: tmp.appendingPathComponent("\(id).ply"),
                                              fileSystem: RealFileSystem())
                try MeshScanAdapter.exportUSDZ(chunks, to: tmp.appendingPathComponent("\(id).usdz"))
                return (ply, chunks.allSatisfy { $0.classification != nil })
            }.value
            try writer.importFile(from: tmp.appendingPathComponent("\(id).ply"), to: PackageFormat.meshPLY(id))
            try writer.importFile(from: tmp.appendingPathComponent("\(id).usdz"), to: PackageFormat.meshUSDZ(id))
            let endedAt = CaptureClock.now()
            let meta = try V2Records.meshMeta(
                id: id, kind: kind, label: MeshKindText.area(kind), engineerID: engineerID, startedAt: startedAt,
                endedAt: endedAt, roomID: nil, checklistItemIDs: [], scanFrameID: frameID, scanFrameNullReason: nil,
                thermalMax: monitor.thermalMax, ply: files.ply, hasClassification: files.classified,
                coverage: status.coverage.summary, coverageNullReason: nil, endedBecause: reason)
            try writer.apply(.addMesh(meta))
            let seconds = Timestamps.date(endedAt).flatMap { e in Timestamps.date(startedAt).map { e.timeIntervalSince($0) } }
            CaptureEvents.record(.captureMeshStopped, ["mesh_id": id, "ended_because": reason.rawValue])
            CaptureEvents.record(.captureMeshSaved, [
                "mesh_id": id, "frame_id": frameID, "vertex_count": "\(files.ply.vertexCount)",
                "face_count": "\(files.ply.faceCount)", "cells_covered": "\(meta.coverage?.cellsCovered ?? 0)",
                "holes": "\(meta.coverage?.holes ?? 0)", "duration_s": "\(Int(seconds ?? 0))",
            ])
            phase = .finished
            if let autoMessage { show(autoMessage, error: true) } else { show("Saved \(id).", error: false) }
            await hub.saveWorldMap(frameID: frameID)
            if reason == .stopped || reason == .segmentLimit || reason == .thermal || reason == .storageLow
                || reason == .batteryLow {
                // The session still runs: place the scan now, while reference points can be tapped.
                tie.configure(frameID: frameID, via: ScanFrames.tie(of: frameID, in: writer.draft) != nil ? viaFrameID : nil)
                showTie = true
            }
        } catch SaveProblem.empty {
            phase = .scanning
            show("Nothing has been scanned yet. Point the iPad at a wall and move slowly.", error: true)
        } catch {
            phase = .scanning
            CaptureEvents.record(.storeWriteFailed, ["code": ErrorCode.storeWriteFailed.rawValue, "area": "mesh"])
            show(ErrorCode.storeWriteFailed.userMessage, error: true)
        }
    }

    /// "Cancel" → "Discard": nothing is saved. The scan frame stays (not placed), so photos taken in it stay valid.
    func discard() {
        guard phase == .scanning else { return }
        phase = .ready
        message = nil
        CaptureEvents.record(.captureMeshStopped, ["frame_id": frameID ?? "", "discarded": "true"])
    }

    func takePhoto() {
        Task {
            do {
                let meta = try await HubPhoto.take(hub: hub, writer: writer, engineerID: engineerID)
                lastPhoto = "Photo \(meta.id) saved"
            } catch PhotoRejected.blank {
                show(PhotoCheck.blankMessage, error: true)
            } catch {
                show("The photo couldn't be saved. Try again.", error: true)
            }
        }
    }

    func scenePhaseChanged(_ phase: ScenePhase) {
        guard phase == .background, self.phase == .scanning else { return }
        // Stop and save inside a background task so iOS gives the app time to finish the files.
        var task = UIBackgroundTaskIdentifier.invalid
        task = UIApplication.shared.beginBackgroundTask(withName: "save-mesh") {
            UIApplication.shared.endBackgroundTask(task)
        }
        Task {
            await stopAndSave(.appBackgrounded, autoMessage: ErrorCode.captureInterrupted.userMessage)
            UIApplication.shared.endBackgroundTask(task)
        }
    }

    /// "Done": save the world map of this session's frame (tied or not), then stop the session.
    func end() async {
        guard !ended else { return }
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
        if supported { hub.end() }
    }

    private func show(_ text: String, error: Bool) {
        message = text
        messageIsError = error
    }
}
#endif
