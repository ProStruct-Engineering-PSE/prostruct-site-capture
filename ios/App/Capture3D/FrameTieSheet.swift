#if os(iOS) && canImport(ARKit)
import ARKit
import Capture3D
import CaptureModels
import FloorPlan
import SwiftUI

// V-B3 (Agent B): "Place in building" (docs/V2_IMPLEMENTATION_BRIEF.md §5.3, docs/V2_ARCHITECTURE.md §4.4). NEEDS
// DEVICE TEST: relocalisation with a saved world map, tapping reference points on real surfaces, the fit. Only
// compiled on the macOS CI runner.
//
// The sheet opens over the live AR view (after "Stop and save" while the session still runs, or from a saved scan's
// row via `PlaceInBuildingScreen`). It is a half-height sheet that lets taps through to the camera view above, so
// reference points are tapped on the live picture. The maths is CaptureKit's: `SharedFrame.solveTwoPoint` and
// `ScanFrameRegistry.tie/markUntied` (journaled as `setScanFrames`). Nothing here is logged except IDs and counts.

/// One wall end on the plan, offered as a reference point ("W-1 start").
struct PlanWallEnd: Identifiable, Hashable {
    let id: String
    let label: String
    let buildingID: String
    let floorID: FloorID
    let point: PlanPoint

    static func == (a: PlanWallEnd, b: PlanWallEnd) -> Bool { a.id == b.id }
    func hash(into h: inout Hasher) { h.combine(id) }
}

enum ReferenceHeight: Hashable { case floor, ceiling, typed }

@MainActor
final class FrameTieModel: ObservableObject {
    enum Mode { case choose, points, skip }

    let writer: VisitWriter
    /// The frame the reference points tie.
    @Published private(set) var targetFrameID: String?
    /// The frame "Skip" marks as not placed (the old scan's frame when placing a saved scan).
    @Published private(set) var skipFrameID: String?
    /// Set when the session relocalised into a tied frame: already placed, nothing to ask.
    @Published private(set) var placedVia: String?
    /// A line above the choices (e.g. the RELOCALISE_FAILED message).
    @Published var notice: String?
    @Published var mode: Mode = .choose
    @Published private(set) var tappedPoint: SIMD3<Float>?
    @Published var pairs: [ReferencePair3D] = []
    @Published var selectedEnd = ""
    @Published var height: ReferenceHeight = .floor
    @Published var typedHeightFt: Double?
    @Published private(set) var fit: FrameTie?
    @Published private(set) var fitText: String?
    @Published var problem: String?
    @Published var skipReason = FrameTieModel.defaultSkipReason

    static let defaultSkipReason = "Could not find reference points"

    init(writer: VisitWriter) { self.writer = writer }

    func configure(frameID: String, skipFrameID: String? = nil, via: String?, notice: String? = nil,
                   startWithPoints: Bool = false) {
        targetFrameID = frameID
        self.skipFrameID = skipFrameID ?? frameID
        placedVia = via
        self.notice = notice
        mode = startWithPoints ? .points : .choose
        pairs = []; selectedEnd = ""; height = .floor; typedHeightFt = nil
        fit = nil; fitText = nil; problem = nil; tappedPoint = nil
        skipReason = Self.defaultSkipReason
    }

    /// A tap on the AR view (only used while picking reference points).
    func tapped(_ point: SIMD3<Float>?) {
        guard mode == .points else { return }
        if let point {
            tappedPoint = point
            problem = nil
        } else {
            problem = "Nothing found there. Tap a wall, floor or the ground closer to you."
        }
    }

    var buildingID: String { writer.draft.floorplan.buildings.first?.id ?? "" }

    /// Both ends of every wall of the building, labelled like "W-1 start".
    var wallEnds: [PlanWallEnd] {
        let b = buildingID
        return writer.draft.floorplan.walls.filter { $0.values.buildingID == b }.flatMap { w in
            [PlanWallEnd(id: "\(w.id)|start", label: "\(w.id) start", buildingID: b, floorID: w.values.floorID,
                         point: w.values.start),
             PlanWallEnd(id: "\(w.id)|end", label: "\(w.id) end", buildingID: b, floorID: w.values.floorID,
                         point: w.values.end)]
        }
    }

    private func floorRecord(_ floor: FloorID, _ building: String) -> FloorValues? {
        writer.draft.floorplan.floors.first { $0.id == floor.rawValue && $0.values.buildingID == building }?.values
    }

    /// Height in feet above the first floor's level for the chosen height, or a problem to show.
    private func heightFt(for end: PlanWallEnd) -> (Double?, String?) {
        let rec = floorRecord(end.floorID, end.buildingID)
        let level = rec?.levelFt ?? (end.floorID == .first ? 0 : nil)
        switch height {
        case .floor:
            guard let level else { return (nil, "This floor's level isn't recorded. Use Typed height.") }
            return (level, nil)
        case .ceiling:
            guard let level, let ceiling = rec?.ceilingHeightFt else {
                return (nil, "This floor's ceiling height isn't recorded. Use Typed height.")
            }
            return (level + ceiling, nil)
        case .typed:
            guard let typed = typedHeightFt, typed.isFinite else { return (nil, "Type the height in feet.") }
            guard let level else { return (nil, "This floor's level isn't recorded. Enter it on the Building step.") }
            return (level + typed, nil)
        }
    }

    func addPoint() {
        guard let p = tappedPoint else { problem = "Tap a point on the camera picture first."; return }
        guard let end = wallEnds.first(where: { $0.id == selectedEnd }) else {
            problem = "Pick the same point on the plan."
            return
        }
        let (z, why) = heightFt(for: end)
        guard let zFt = z else { problem = why; return }
        let m = FrameMath.metresPerFoot
        pairs.append(ReferencePair3D(label: end.label,
                                     building: Vec3(end.point.xFt * m, end.point.yFt * m, zFt * m),
                                     session: Vec3(Double(p.x), Double(p.y), Double(p.z))))
        tappedPoint = nil
        selectedEnd = ""
        fit = nil
        fitText = nil
        problem = nil
    }

    func removePairs(at offsets: IndexSet) {
        pairs.remove(atOffsets: offsets)
        fit = nil
        fitText = nil
    }

    func checkFit() {
        guard let frame = targetFrameID else { return }
        do {
            let tie = try SharedFrame.solveTwoPoint(pairs, buildingID: buildingID)
            fit = tie
            fitText = "Fits within \(String(format: "%.1f", tie.residualIn ?? 0)) in"
            problem = nil
        } catch {
            fit = nil
            fitText = ErrorCode.frameTieFailed.userMessage
            CaptureEvents.record(.captureFrameTieFailed, ["frame_id": frame, "point_count": "\(pairs.count)",
                                                          "code": ErrorCode.frameTieFailed.rawValue])
        }
    }

    /// Journal the tie. True = saved.
    func savePlacement() -> Bool {
        guard let frame = targetFrameID, let tie = fit else { return false }
        do {
            try ScanFrames.tie(frame, tie, writer: writer)
            CaptureEvents.record(.captureFrameTied, ["frame_id": frame, "method": TieMethod.twoPoint.rawValue,
                                                     "point_count": "\(pairs.count)"])
            return true
        } catch {
            problem = ErrorCode.storeWriteFailed.userMessage
            return false
        }
    }

    /// Keep the scan without a position, with the engineer's reason. True = saved.
    func skip() -> Bool {
        guard let frame = skipFrameID else { return false }
        let reason = skipReason.trimmingCharacters(in: .whitespacesAndNewlines)
        guard reason.count >= 3 else { problem = "Write a short reason (3 letters or more)."; return false }
        do {
            try ScanFrames.markUntied(frame, reason: reason, writer: writer)
            return true
        } catch {
            problem = ErrorCode.storeWriteFailed.userMessage
            return false
        }
    }
}

/// The "Place in building" sheet (§5.3).
struct FrameTieSheet: View {
    @ObservedObject var model: FrameTieModel
    let onFinished: () -> Void

    var body: some View {
        NavigationStack {
            Form {
                if let via = model.placedVia {
                    Section {
                        Label(CaptureText.placed(sameAs: via), systemImage: "checkmark.seal.fill").foregroundStyle(Brand.success)
                        Button("Done", action: onFinished).buttonStyle(.borderedProminent)
                    }
                } else {
                    if let notice = model.notice { Section { Text(notice).font(.callout) } }
                    switch model.mode {
                    case .choose: choices
                    case .skip: skipSection
                    case .points: pointsSections
                    }
                }
                if let p = model.problem { Section { Text(p).foregroundStyle(Brand.error) } }
            }
            .navigationTitle("Place in building")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private var choices: some View {
        Section {
            Button("Use reference points") { model.mode = .points }
            Button("Skip (keep without position)") { model.mode = .skip }
        } footer: {
            Text("Placing a scan tells the app where it sits on the floor plan. Property lines stay taped.")
        }
    }

    private var skipSection: some View {
        Section("Why can't this scan be placed?") {
            TextField("Reason", text: $model.skipReason, axis: .vertical)
            Button("Skip (keep without position)") { if model.skip() { onFinished() } }
                .buttonStyle(.borderedProminent)
            Button("Back") { model.mode = .choose }
        }
    }

    @ViewBuilder private var pointsSections: some View {
        Section("Reference points") {
            Text("Tap a point you can also find on the plan").font(.callout)
            if model.tappedPoint != nil {
                Label("Point tapped", systemImage: "scope").foregroundStyle(Brand.success)
                Picker("Pick the same point on the plan", selection: $model.selectedEnd) {
                    Text("Choose…").tag("")
                    ForEach(model.wallEnds) { Text($0.label).tag($0.id) }
                }
                Picker("Height", selection: $model.height) {
                    Text("At floor level").tag(ReferenceHeight.floor)
                    Text("At ceiling level").tag(ReferenceHeight.ceiling)
                    Text("Typed height").tag(ReferenceHeight.typed)
                }
                .pickerStyle(.segmented)
                if model.height == .typed {
                    TextField("Feet above this floor (negative = below)", value: $model.typedHeightFt, format: .number)
                        .keyboardType(.numbersAndPunctuation)
                }
                Button("Add point") { model.addPoint() }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.selectedEnd.isEmpty)
            } else {
                Text("No point tapped yet.").font(.footnote).foregroundStyle(.secondary)
            }
            if model.wallEnds.isEmpty {
                Text("The plan has no walls yet. Scan a room first, or Skip.").font(.footnote).foregroundStyle(Brand.warning)
            }
        }
        if !model.pairs.isEmpty {
            Section("Points (\(model.pairs.count))") {
                ForEach(Array(model.pairs.enumerated()), id: \.offset) { _, p in Text(p.label) }
                    .onDelete { model.removePairs(at: $0) }
            }
        }
        if model.pairs.count >= 2 {
            Section {
                Button("Check fit") { model.checkFit() }
                if let text = model.fitText {
                    Text(text).foregroundStyle(model.fit == nil ? Brand.error : .primary)
                }
                Button("Save placement") { if model.savePlacement() { onFinished() } }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.fit == nil)
            }
        }
        Section { Button("Skip (keep without position)") { model.mode = .skip } }
    }
}

/// "Place in building" from a saved scan's row: starts a session with that scan's own world map ("Finding where this
/// scan was…"), then reference points tie the old frame. If it can't relocalise within 30 s (RELOCALISE_FAILED),
/// reference points tie this new session's frame and the old scan stays not placed (§5.3).
struct PlaceInBuildingScreen: View {
    @StateObject private var model: PlaceInBuildingModel
    let onDone: () -> Void

    init(writer: VisitWriter, frameID: String, onDone: @escaping () -> Void) {
        _model = StateObject(wrappedValue: PlaceInBuildingModel(writer: writer, oldFrameID: frameID))
        self.onDone = onDone
    }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .top) {
                HubARView(hub: model.hub, onTap: { model.tie.tapped($0) })
                    .ignoresSafeArea(edges: .bottom)
                VStack(spacing: 8) {
                    ScreenCaptureBanner(area: "place_in_building")
                    if let chip = model.chip {
                        Text(chip).font(.callout.weight(.semibold)).padding(8)
                            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: Brand.cornerRadius))
                    }
                }
                .padding()
            }
            .navigationTitle("Place in building")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { Task { await model.end(); onDone() } }
                }
            }
            .sheet(isPresented: $model.showSheet) {
                FrameTieSheet(model: model.tie, onFinished: { Task { await model.end(); onDone() } })
                    .presentationDetents([.medium, .large])
                    .presentationBackgroundInteraction(.enabled(upThrough: .medium))
                    .interactiveDismissDisabled()
            }
        }
        .onAppear { model.appear() }
        .onDisappear { model.disappear() }
    }
}

@MainActor
final class PlaceInBuildingModel: ObservableObject {
    let writer: VisitWriter
    let oldFrameID: String
    let hub = ARSessionHub.shared
    let tie: FrameTieModel
    private let adapter = MeshScanAdapter()
    @Published var chip: String?
    @Published var showSheet = false
    private var timer: Timer?
    private var newFrameID: String?
    private var ended = false

    init(writer: VisitWriter, oldFrameID: String) {
        self.writer = writer
        self.oldFrameID = oldFrameID
        tie = FrameTieModel(writer: writer)
    }

    func appear() {
        guard MeshScanAdapter.isSupported else {
            chip = ErrorCode.captureNotSupported.userMessage
            return
        }
        hub.visitFolder = V2Paths.visitFolder(writer)
        guard let map = hub.loadWorldMap(frameID: oldFrameID) else { relocaliseFailed(); return }
        adapter.onRelocalised = { [weak self] seconds in self?.relocalised(seconds) }
        adapter.attach(to: hub.begin(.mesh, initialWorldMap: map), watchRelocalisation: true)
        chip = CaptureText.findingThisScan
        CaptureEvents.record(.captureRelocaliseStarted, ["frame_id": oldFrameID])
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.adapter.relocalisationTimedOut else { return }
                self.relocaliseFailed()
            }
        }
    }

    private func relocalised(_ seconds: Int) {
        timer?.invalidate()
        // The live session is now in the old scan's frame: reference points tapped now tie that frame.
        hub.currentFrameID = oldFrameID
        CaptureEvents.record(.captureRelocaliseDone, ["frame_id": oldFrameID, "seconds": "\(seconds)"])
        chip = "Found the place of \(oldFrameID)."
        tie.configure(frameID: oldFrameID, via: nil, notice: "Found where this scan was. Add reference points to place it.",
                      startWithPoints: true)
        showSheet = true
    }

    private func relocaliseFailed() {
        timer?.invalidate()
        adapter.stopWatchingRelocalisation()
        CaptureEvents.record(.captureRelocaliseFailed, ["frame_id": oldFrameID,
                                                        "code": ErrorCode.relocaliseFailed.rawValue])
        // Fresh session without the map; its own frame is the one reference points tie.
        adapter.attach(to: hub.begin(.mesh, initialWorldMap: nil), watchRelocalisation: false)
        do {
            let id = try ScanFrames.open(label: "Placement session for \(oldFrameID)", writer: writer)
            newFrameID = id
            hub.currentFrameID = id
            chip = CaptureText.notPlacedYet
            tie.configure(frameID: id, skipFrameID: oldFrameID, via: nil,
                          notice: ErrorCode.relocaliseFailed.userMessage + " Reference points place this new session; the earlier scan stays not placed.")
        } catch {
            chip = ErrorCode.storeWriteFailed.userMessage
        }
        showSheet = true
    }

    func end() async {
        guard !ended else { return }
        ended = true
        timer?.invalidate()
        showSheet = false
        if let id = newFrameID { await hub.saveWorldMap(frameID: id) }
        hub.end()
    }

    func disappear() {
        timer?.invalidate()
        if !ended { ended = true; hub.end() }
    }
}
#endif
