#if os(iOS)
import Capture3D
import CaptureModels
import FloorPlan
import SwiftUI
#if canImport(RoomPlan)
import ARKit
import RoomPlan
#endif

// B-05: RoomPlan room scan. NEEDS DEVICE TEST (LiDAR device): scanning, export, multi-room in one session, redo.
//
// Flow: pick a room name (or a room to redo) -> scan -> Done -> RoomPlan processes -> we save scans/R-n.usdz and
// scans/R-n.json (Apple's CapturedRoom JSON, evidence only), send .addRoomScan, then re-merge the floor's rooms
// (FloorPlanMerger) and send the wall/opening/room upserts. "Scan next room" keeps the same AR session, so the rooms
// share one frame (RoomPlan multi-room). A room scanned after leaving this screen is in a new frame: it is kept
// aside until aligned with two reference points (FloorAlignment).
//
// First device test fixes (logic in CaptureKit FloorPlan, tested on Linux): a hint to scan an open space once; rooms
// that cover the same floor ask "same open space, or a redo?" (A2); gaps in a room outline and short low pieces that
// may be furniture are answered here (A3); the automatic origin is confirmed against the building setup words (A4).

/// The room scan screen. Agent C presents it for one building and floor.
public struct RoomScanScreen: View {
    @StateObject private var model: RoomScanModel
    private let onDone: () -> Void

    public init(writer: VisitWriter, buildingID: String, floor: FloorID, engineerID: String,
                onDone: @escaping () -> Void) {
        _model = StateObject(wrappedValue: RoomScanModel(writer: writer, buildingID: buildingID, floor: floor,
                                                         engineerID: engineerID))
        self.onDone = onDone
    }

    public var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScreenCaptureBanner(area: "room_scan").padding(.horizontal)
                content
            }
                .navigationTitle("Rooms: \(model.floor.rawValue.capitalized) floor")
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        if model.phase != .scanning && model.phase != .processing {
                            Button("Done") { model.end(); onDone() }
                        }
                    }
                }
                .sheet(isPresented: $model.showAlignment) { AlignmentSheet(model: model) }
                .sheet(item: $model.gapToAnswer) { gap in GapAnswerSheet(model: model, gap: gap) }
        }
    }

    @ViewBuilder private var content: some View {
        #if canImport(RoomPlan)
        if !RoomCaptureSession.isSupported {
            ContentUnavailableView("Room scanning needs LiDAR",
                                   systemImage: "camera.metering.unknown",
                                   description: Text("This device can't scan rooms. Use an iPad Pro or iPhone Pro with LiDAR, or enter walls by tape."))
        } else {
            switch model.phase {
            case .choosing: chooser
            case .scanning, .processing: scanner
            }
        }
        #else
        ContentUnavailableView("Room scanning isn't available", systemImage: "xmark.octagon")
        #endif
    }

    private var chooser: some View {
        Form {
            if let message = model.message {
                Section { Text(message).foregroundStyle(model.messageIsError ? .red : .primary) }
            }
            Section("Scan a room") {
                Picker("Room", selection: $model.target) {
                    ForEach(ScannedRoom.namePickList, id: \.self) { Text("New: \($0)").tag(RoomTarget.new(name: $0)) }
                    ForEach(model.redoChoices, id: \.id) { r in
                        Text("Redo \(r.id) (\(r.values.name))").tag(RoomTarget.redo(roomID: r.id, name: r.values.name))
                    }
                }
                Button(model.hasScannedInThisSession ? "Scan next room" : "Start scan") { model.startScan() }
                    .buttonStyle(.borderedProminent)
                Text("Scan connected rooms one after another without leaving this screen, so they line up.")
                    .font(.footnote).foregroundStyle(.secondary)
                Text(RoomOverlap.scanHint).font(.footnote).foregroundStyle(.secondary)
            }
            checks
            if !model.pendingRooms.isEmpty {
                Section("Not on the plan yet") {
                    ForEach(model.pendingRooms, id: \.roomID) { r in Text("\(r.roomID) \(r.name): needs alignment") }
                    Button("Align with two reference points") { model.showAlignment = true }
                }
            }
            Section("Plan") {
                PlanPreview(walls: model.floorWalls, openings: model.floorOpenings)
                    .frame(height: 320)
                Text(model.foundSummary).font(.footnote)
            }
            if !model.floorWalls.isEmpty {
                Section("Origin and x direction") {
                    Text("Pick the corner the whole building is measured from. +x runs along the chosen wall.")
                        .font(.footnote).foregroundStyle(.secondary)
                    ForEach(model.floorWalls, id: \.id) { w in
                        Menu("\(w.id): \(Units.feetInches(w.values.lengthFt)) \(w.values.side.rawValue)") {
                            Button("Origin at its start, +x along it") { model.setOrigin(wallID: w.id, end: .start) }
                            Button("Origin at its end, +x along it") { model.setOrigin(wallID: w.id, end: .end) }
                        }
                    }
                }
            }
            if !model.warnings.isEmpty {
                Section("Check") { ForEach(model.warnings, id: \.self) { Text($0).font(.footnote) } }
            }
        }
    }

    /// A2-A4: questions the engineer must answer about the scanned rooms and the origin.
    @ViewBuilder private var checks: some View {
        if !model.overlapQuestions.isEmpty {
            Section("Same space?") {
                ForEach(model.overlapQuestions) { q in
                    Text(q.question).font(.footnote)
                    Button("Same open space: one room (\(q.otherName) / \(q.roomName))") { model.answerOverlap(q, .openSpace) }
                    Button("Redo of \(q.otherRoomID): replace it") { model.answerOverlap(q, .redo) }
                    Button("Separate rooms") { model.answerOverlap(q, .separate) }
                }
            }
        }
        if !model.openGaps.isEmpty {
            Section("Room outline not closed") {
                Text("Never drawn in for you. Rescan, tape it, mark it as an open side, or give a reason.")
                    .font(.footnote).foregroundStyle(.secondary)
                ForEach(model.openGaps) { g in
                    Button("\(g.roomID): \(g.sizeText) \(g.whereText)") { model.gapToAnswer = g }.font(.footnote)
                }
            }
        }
        if !model.openFurniture.isEmpty {
            Section("May be furniture") {
                ForEach(model.openFurniture) { f in
                    Text(f.question).font(.footnote)
                    HStack {
                        Button("Keep") { model.answerFurniture(f, .keep) }.buttonStyle(.bordered)
                        Button("Remove", role: .destructive) { model.answerFurniture(f, .remove) }.buttonStyle(.bordered)
                    }
                }
            }
        }
        if !model.originProblems.isEmpty {
            Section("Origin check") {
                ForEach(model.originProblems, id: \.self) { Text($0).font(.footnote) }
                if let w = model.setupWords {
                    Text("Building setup: \(w.origin); x \(w.xAxis); y \(w.yAxis)").font(.footnote)
                }
                if let w = model.plannedWords {
                    Text("Planned before: \(w.origin); x \(w.xAxis)").font(.footnote).foregroundStyle(.secondary)
                }
                Text("Move the origin with the walls below if needed, then:").font(.footnote).foregroundStyle(.secondary)
                Button("The origin on the plan is the building setup corner") { model.confirmOrigin(.matchesBuildingSetup) }
                Menu("That corner isn't in the scan: use the one on the plan") {
                    Button("x runs the same way as planned") { model.confirmOrigin(.differentCorner(xTurnDeg: 0)) }
                    Button("x is turned 90 degrees left (counter-clockwise)") { model.confirmOrigin(.differentCorner(xTurnDeg: 90)) }
                    Button("x runs the opposite way") { model.confirmOrigin(.differentCorner(xTurnDeg: 180)) }
                    Button("x is turned 90 degrees right (clockwise)") { model.confirmOrigin(.differentCorner(xTurnDeg: 270)) }
                }
            }
        }
    }

    #if canImport(RoomPlan)
    private var scanner: some View {
        ZStack(alignment: .bottom) {
            RoomCaptureContainer(controller: model.controller).ignoresSafeArea()
            VStack(spacing: 8) {
                Text(model.liveSummary).font(.footnote).padding(6).background(.thinMaterial, in: Capsule())
                if model.phase == .processing {
                    ProgressView("Processing the scan…").padding().background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))
                } else {
                    // B7 (layout only): "Done scanning Living room / Dining room" didn't fit next to Cancel and Photo
                    // on an iPhone in portrait. Done goes on its own line when needed; large buttons for gloved hands.
                    ViewThatFits(in: .horizontal) {
                        HStack {
                            Button("Cancel", role: .cancel) { model.cancelScan() }.buttonStyle(.bordered)
                            Button { model.takePhotoDuringScan() } label: { Label("Photo", systemImage: "camera") }
                                .buttonStyle(.bordered)
                            Button("Done scanning \(model.target.name)") { model.finishScan() }.buttonStyle(.borderedProminent)
                        }
                        VStack(spacing: 8) {
                            Button("Done scanning \(model.target.name)") { model.finishScan() }.buttonStyle(.borderedProminent)
                            HStack {
                                Button("Cancel", role: .cancel) { model.cancelScan() }.buttonStyle(.bordered)
                                Button { model.takePhotoDuringScan() } label: { Label("Photo", systemImage: "camera") }
                                    .buttonStyle(.bordered)
                            }
                        }
                    }
                    .controlSize(.large)
                }
            }
            .padding(.horizontal)
            .padding(.bottom, 24)
        }
    }
    #else
    private var scanner: some View { EmptyView() }
    #endif
}

enum RoomTarget: Hashable {
    case new(name: String)
    case redo(roomID: String, name: String)
    var name: String {
        switch self { case .new(let n), .redo(_, let n): return n }
    }
}

@MainActor
final class RoomScanModel: ObservableObject {
    enum Phase { case choosing, scanning, processing }

    let writer: VisitWriter
    let buildingID: String
    let floor: FloorID
    let engineerID: String
    /// One frame per presentation of this screen: rooms scanned here share the AR session's world frame.
    let sessionFrame = "session:\(UUID().uuidString)"
    /// Journaled in the visit (VisitDraft.captureState); read fresh each time.
    private var state: CaptureState { PlanSender.state(writer) }

    @Published var phase: Phase = .choosing
    @Published var target: RoomTarget = .new(name: ScannedRoom.namePickList[0])
    @Published var message: String?
    @Published var messageIsError = false
    @Published var warnings: [String] = []
    @Published var liveSummary = ""
    @Published var showAlignment = false
    /// A3: the gap the engineer is answering (sheet).
    @Published var gapToAnswer: RoomGap?
    @Published private(set) var hasScannedInThisSession = false
    @Published private(set) var revision = 0

    #if canImport(RoomPlan)
    lazy var controller: RoomCaptureController = {
        let c = RoomCaptureController()
        c.onLiveUpdate = { [weak self] text in self?.liveSummary = text }
        c.onFinished = { [weak self] room, error in self?.didFinish(room: room, error: error) }
        return c
    }()
    /// Rooms captured in this session (for StructureBuilder's merged floor model).
    private var sessionRooms: [String: CapturedRoom] = [:]
    #endif

    init(writer: VisitWriter, buildingID: String, floor: FloorID, engineerID: String) {
        self.writer = writer; self.buildingID = buildingID; self.floor = floor; self.engineerID = engineerID
    }

    var floorWalls: [Record<WallValues>] {
        _ = revision
        return writer.draft.floorplan.walls.filter { $0.values.buildingID == buildingID && $0.values.floorID == floor }
    }
    var floorOpenings: [Record<OpeningValues>] {
        let ids = Set(floorWalls.map(\.id))
        return writer.draft.floorplan.openings.filter { ids.contains($0.values.wallID) }
    }
    var redoChoices: [Record<RoomValues>] {
        _ = revision
        return writer.draft.floorplan.rooms.filter {
            $0.values.floorID == floor && state.roomBuildings[$0.id] == buildingID
        }
    }
    var pendingRooms: [ScannedRoom] {
        _ = revision
        return state.pendingRooms.values.filter { state.roomBuildings[$0.roomID] == buildingID }
            .sorted { $0.roomID < $1.roomID }
    }
    var foundSummary: String {
        let o = floorOpenings
        return "\(floorWalls.count) walls, \(o.filter { $0.values.kind == .door }.count) doors, "
            + "\(o.filter { $0.values.kind == .window }.count) windows, "
            + "\(o.filter { $0.values.kind == .opening }.count) openings on this floor"
    }

    // MARK: scanning

    /// The room being scanned (chosen at the start, so photos taken during the scan can name it).
    private(set) var scanRoomID = ""

    func startScan() {
        message = nil
        switch target {
        case .redo(let id, _): scanRoomID = id
        case .new:
            let existing = writer.draft.floorplan.rooms.map(\.id) + writer.draft.scannedRooms
                + Array(state.rooms.keys) + Array(state.pendingRooms.keys)
            scanRoomID = Identifiers.next(prefix: .room, existing: existing)
        }
        #if canImport(RoomPlan)
        phase = .scanning
        // v2 (V-03): with the setting on, this RoomPlan session is a scan frame, so photos and notes during the scan
        // get their pose in it. Never in a v1 visit (setting off).
        if V2CaptureSetting.isEnabled {
            do {
                let opened = try RoomPlanFrames.frame(forSession: sessionFrame, label: "Room scans (RoomPlan)",
                                                      startedAt: CaptureClock.now(), in: writer.draft)
                try PlanSender.send(opened.changes, writer: writer)
            } catch {
                CaptureEvents.record(.storeWriteFailed, ["code": ErrorCode.storeWriteFailed.rawValue, "area": "scan_frame"])
            }
        }
        controller.start()
        ActiveScan.shared.set(controller.arSession, roomID: scanRoomID, sessionFrame: sessionFrame)
        #endif
    }

    /// A photo during the scan: high-resolution AR frame with the camera pose in this scan's frame.
    func takePhotoDuringScan() {
        #if canImport(RoomPlan)
        let session = controller.arSession, roomID = scanRoomID
        Task {
            do {
                let (jpeg, pose) = try await PhotoSaver.captureFromAR(session, roomID: roomID)
                // v2 (V-03): the same camera transform in this RoomPlan session's scan frame (nil = setting off).
                let scanPose = pose.flatMap { RoomPlanFrames.pose(session: sessionFrame, transformM: $0.transform,
                                                                  in: writer.draft) }
                // A1: a very dark frame is kept during a scan (no time to ask); a blank one is never saved.
                let saved = try PhotoSaver.save(jpeg: jpeg, pose: pose, gps: nil,
                                                gpsNullReason: "Not read during a room scan", writer: writer,
                                                engineerID: engineerID, context: PhotoContext(roomID: roomID),
                                                allowDark: true,
                                                v2: ScanFrames.v2Position(pose: scanPose, draft: writer.draft,
                                                                          reason: ScanFrames.roomScanReason))
                let (stats, exif) = PhotoJPEG.stats(jpeg)
                let dark = PhotoCheck.evaluate(stats, exif: exif) == .dark
                if dark { CaptureEvents.record(.capturePhotoDarkWarned, ["path": "scan", "kept": "true"]) }
                liveSummary = (dark ? "Photo \(saved.id) saved, very dark. " : "Photo saved. ") + liveSummary
            } catch PhotoRejected.blank {
                // Shown on the scanner itself (the message area is only on the room chooser).
                liveSummary = "No picture: the camera gave a black frame. Not saved. " + liveSummary
                show(error: PhotoCheck.blankMessage)
            } catch {
                show(error: "The photo during the scan couldn't be saved.")
            }
        }
        #endif
    }

    func finishScan() {
        #if canImport(RoomPlan)
        phase = .processing
        ActiveScan.shared.set(nil, roomID: nil)
        controller.stop()
        #endif
    }

    func cancelScan() {
        #if canImport(RoomPlan)
        ActiveScan.shared.set(nil, roomID: nil)
        controller.cancel()
        #endif
        phase = .choosing
    }

    func end() {
        #if canImport(RoomPlan)
        ActiveScan.shared.set(nil, roomID: nil)
        controller.end()
        #endif
    }

    #if canImport(RoomPlan)
    private func didFinish(room: CapturedRoom?, error: Error?) {
        guard phase != .choosing else { return }
        guard let room, error == nil else {
            show(error: "The scan didn't finish. Try again: move slowly and keep the walls in view.")
            phase = .choosing
            return
        }
        do {
            try save(room)
        } catch {
            CaptureEvents.record(.storeWriteFailed, ["code": ErrorCode.storeWriteFailed.rawValue, "area": "room_scan"])
            show(error: ErrorCode.storeWriteFailed.userMessage)
        }
        phase = .choosing
    }

    private func save(_ room: CapturedRoom) throws {
        let roomID = scanRoomID
        // 1. Files first (atomic), then the change that names them.
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).usdz")
        try room.export(to: tmp, exportOptions: .parametric)
        try writer.importFile(from: tmp, to: PackageFormat.roomScan(roomID))
        try? FileManager.default.removeItem(at: tmp)
        try writer.saveFile(try JSONEncoder().encode(room), at: PackageFormat.roomScanData(roomID))
        try writer.apply(.addRoomScan(roomID: roomID))

        // 2. Plain values for the merge, in this session's frame; then state + plan changes, state first.
        let scanned = RoomPlanAdapter.scannedRoom(room, roomID: roomID, name: target.name, floor: floor,
                                                  frame: sessionFrame)
        let (plan, aligned) = try CapturePlanner.roomScanned(scanned, buildingID: buildingID, in: writer.draft,
                                                             engineerID: engineerID, recordedAt: CaptureClock.now())
        sessionRooms[roomID] = room
        hasScannedInThisSession = true
        CaptureEvents.record(.captureScanSaved, [
            "room_id": roomID, "floor_id": floor.rawValue, "walls": "\(room.walls.count)",
            "doors": "\(room.doors.count)", "windows": "\(room.windows.count)", "openings": "\(room.openings.count)",
            "aligned": aligned ? "true" : "false",
        ])
        // 3. Send. Until the new session is aligned, the room's previous scan (if any) stays on the plan.
        try send(plan)
        message = aligned ? "\(roomID) saved: \(RoomPlanAdapter.summary(room))."
            : "\(roomID) saved. It was scanned in a new session: align it to put it on the plan."
        if let q = plan.overlaps.first { message = (message ?? "") + " " + q.question + " Answer it below." }
        messageIsError = false
        revision += 1
        Task { await exportFloorModel() }
    }

    /// Evidence only: RoomPlan's merged model of the rooms scanned in this session (iOS 17 StructureBuilder).
    /// The plan values come from FloorPlanMerger, not from this model.
    /// Only the rooms of this session are in it (rooms from other sessions are in other frames).
    private func exportFloorModel() async {
        let rooms = sessionRooms.keys.sorted().compactMap { sessionRooms[$0] }
        guard !rooms.isEmpty else { return }
        do {
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).usdz")
            if rooms.count == 1 {
                try rooms[0].export(to: tmp, exportOptions: .parametric)
            } else {
                let builder = StructureBuilder(options: [.beautifyObjects])
                let structure = try await builder.capturedStructure(from: rooms)
                try structure.export(to: tmp, exportOptions: .parametric)
            }
            try writer.importFile(from: tmp, to: PackageFormat.floorPlanModel(floor))
            try? FileManager.default.removeItem(at: tmp)
        } catch {
            // The per-room scans and the plan values are already saved; the merged model is optional evidence.
            warnings.append("The merged 3D model of this floor couldn't be built. Room scans are saved.")
        }
    }
    #endif

    // MARK: plan

    private func send(_ plan: CapturePlanner.Plan) throws {
        try PlanSender.send(plan, writer: writer)
        warnings = plan.warnings.map(\.message)
            + plan.scaleWarnings.map { "Tape check \($0) is over the limit after the new scan. Check it." }
        revision += 1
    }

    // MARK: first device test checks (A2-A4); logic in FloorPlan

    var overlapQuestions: [RoomOverlap.Question] {
        _ = revision
        return RoomOverlap.questions(in: state, buildingID: buildingID)
    }
    var openGaps: [RoomGap] {
        _ = revision
        let floorRooms = Set(writer.draft.floorplan.rooms.filter { $0.values.floorID == floor }.map(\.id))
        return RoomGaps.all(in: writer.draft)
            .filter { floorRooms.contains($0.gap.roomID) && !($0.decision?.resolves ?? false) }.map(\.gap)
    }
    var openFurniture: [PossibleFurniture] {
        _ = revision
        let s = state
        return RoomGaps.possibleFurniture(in: s)
            .filter { s.stubDecisions[$0.surfaceIdentifier] == nil && s.roomBuildings[$0.roomID] == buildingID }
    }
    var originProblems: [String] {
        _ = revision
        return OriginCheck.problems(in: writer.draft, buildingID: buildingID)
    }
    var setupWords: OriginWords? {
        writer.draft.floorplan.buildings.first { $0.id == buildingID }.map { OriginWords($0.values) }
    }
    var plannedWords: OriginWords? { state.buildings[buildingID]?.plannedWords }

    func answerOverlap(_ q: RoomOverlap.Question, _ decision: RoomOverlap.Decision) {
        do {
            try send(try CapturePlanner.resolveOverlap(roomID: q.roomID, otherRoomID: q.otherRoomID, decision: decision,
                                                       in: writer.draft, engineerID: engineerID,
                                                       recordedAt: CaptureClock.now()))
            switch decision {
            case .openSpace: message = "\(q.roomID) is now part of \(q.otherRoomID): one room."
            case .redo: message = "\(q.otherRoomID) replaced by the new scan."
            case .separate: message = "Kept as separate rooms."
            }
            messageIsError = false
        } catch {
            show(error: ErrorCode.storeWriteFailed.userMessage)
        }
    }

    /// Returns an error message, or nil when saved.
    func answerGap(_ gap: RoomGap, _ decision: GapDecision) -> String? {
        do {
            try send(try CapturePlanner.decideGap(decision, gapKey: gap.key, buildingID: buildingID, in: writer.draft,
                                                  engineerID: engineerID, recordedAt: CaptureClock.now()))
            return nil
        } catch MergeError.badGapAnswer {
            return "Type a length over 0, or a reason of at least 3 letters."
        } catch {
            return ErrorCode.storeWriteFailed.userMessage
        }
    }

    func answerFurniture(_ f: PossibleFurniture, _ decision: StubDecision) {
        do {
            try send(try CapturePlanner.decideFurniture(decision, surfaceIdentifier: f.surfaceIdentifier,
                                                        buildingID: buildingID, in: writer.draft,
                                                        engineerID: engineerID, recordedAt: CaptureClock.now()))
        } catch {
            show(error: ErrorCode.storeWriteFailed.userMessage)
        }
    }

    func confirmOrigin(_ c: OriginConfirmation) {
        do {
            try send(try CapturePlanner.confirmOrigin(c, buildingID: buildingID, in: writer.draft,
                                                      engineerID: engineerID, recordedAt: CaptureClock.now()))
            message = c == .matchesBuildingSetup ? "Origin confirmed: it is the building setup corner."
                : "Origin saved in words on the building, with a note that it differs from the planned corner."
            messageIsError = false
        } catch MergeError.noBuildingSetup {
            show(error: "Set up the building first (origin words), then confirm the origin.")
        } catch {
            show(error: ErrorCode.storeWriteFailed.userMessage)
        }
    }

    /// Move the origin to an end of a merged wall, +x along that wall. Every floor of the building follows.
    func setOrigin(wallID: String, end: WallEnd) {
        let state = self.state
        guard let building = state.buildings[buildingID], let current = building.origin,
              let w = floorWalls.first(where: { $0.id == wallID }) else { return }
        do {
            let toBuilding = try FloorPlanMerger.originTransform(current, rooms: Array(state.rooms.values),
                                                                 referenceFrame: building.referenceFrame,
                                                                 frameTransforms: state.frameTransforms)
            func reference(_ p: PlanPoint) -> Vec2 {
                toBuilding.inverse.apply(Vec2(WorldTransform.metres(fromFeet: p.xFt), WorldTransform.metres(fromFeet: p.yFt)))
            }
            let (o, x) = end == .start ? (w.values.start, w.values.end) : (w.values.end, w.values.start)
            try send(try CapturePlanner.setOrigin(.points(origin: reference(o), xToward: reference(x)),
                                                  buildingID: buildingID, in: writer.draft, engineerID: engineerID,
                                                  recordedAt: CaptureClock.now()))
            message = "Origin moved to the \(end.rawValue) of \(wallID). Every floor of the building now uses it. "
                + "Now say in Origin check whether this is the building setup corner."
            messageIsError = false
        } catch {
            show(error: "The origin couldn't be moved. \(error)")
        }
    }

    // MARK: alignment (B-02)

    struct Corner: Hashable, Identifiable {
        var id: String { label }
        var label: String
        var point: Vec2
    }

    /// Corners already on the plan (any floor of this building), in the reference frame.
    var referenceCorners: [Corner] {
        guard let building = state.buildings[buildingID], let origin = building.origin,
              let t = try? FloorPlanMerger.originTransform(origin, rooms: Array(state.rooms.values),
                                                           referenceFrame: building.referenceFrame,
                                                           frameTransforms: state.frameTransforms) else { return [] }
        return writer.draft.floorplan.walls.filter { $0.values.buildingID == buildingID }.flatMap { w in
            [(w.values.start, "start"), (w.values.end, "end")].map { p, e in
                Corner(label: "\(w.values.floorID.rawValue) \(w.id) \(e)",
                       point: t.inverse.apply(Vec2(WorldTransform.metres(fromFeet: p.xFt),
                                                   WorldTransform.metres(fromFeet: p.yFt))))
            }
        }
    }

    /// Corners of the rooms waiting for alignment, in their own frame.
    func pendingCorners(frame: String) -> [Corner] {
        pendingRooms.filter { $0.frame == frame }.flatMap { r in
            r.walls.enumerated().flatMap { i, w in
                [Corner(label: "\(r.roomID) wall \(i + 1) start", point: w.start),
                 Corner(label: "\(r.roomID) wall \(i + 1) end", point: w.end)]
            }
        }
    }

    var pendingFrames: [String] { Array(Set(pendingRooms.map(\.frame))).sorted() }

    /// Solve and save the alignment of `frame`, then put its rooms on the plan. Returns an error message or nil.
    func align(frame: String, pairs: [ReferencePair]) -> String? {
        do {
            let fit = try FloorAlignment.solve(pairs)
            try send(try CapturePlanner.aligned(frame: frame, transform: fit.transform, buildingID: buildingID,
                                                in: writer.draft, engineerID: engineerID,
                                                recordedAt: CaptureClock.now()))
            message = "Aligned: reference points agree within \(Units.inchesText(fit.maxResidualIn)). "
                + "Check the plan against a tape measurement."
            messageIsError = false
            return nil
        } catch let e as AlignmentError {
            return e.message
        } catch {
            return ErrorCode.storeWriteFailed.userMessage
        }
    }

    private func show(error text: String) { message = text; messageIsError = true }
}

/// A3: answer one gap in a room outline. The missing wall is never drawn in.
struct GapAnswerSheet: View {
    @ObservedObject var model: RoomScanModel
    let gap: RoomGap
    @Environment(\.dismiss) private var dismiss
    @State private var taped = ""
    @State private var reason = "Furniture in the way"
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section { Text("\(gap.roomID): \(gap.sizeText) \(gap.whereText).").font(.footnote) }
                Section {
                    Button("I'll rescan this room") { answer(.rescan) }
                    Button("Open side: there is no wall here") { answer(.openSide) }
                }
                Section("Taped length") {
                    TextField("7' 0\"", text: $taped)
                    Button("Save taped length") {
                        if let ft = Units.parseFeet(taped), ft > 0 { answer(.taped(lengthFt: ft)) } else {
                            error = "Type a length like 7' 1/2\"."
                        }
                    }
                }
                Section("Reason") {
                    TextField("Why it can't be captured", text: $reason, axis: .vertical)
                    Button("Save reason") { answer(.reason(reason)) }
                }
                if let error { Section { Text(error).foregroundStyle(.red) } }
            }
            .navigationTitle("Gap in the outline")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }

    private func answer(_ d: GapDecision) {
        if let e = model.answerGap(gap, d) { error = e } else { dismiss() }
    }
}

/// Pick two corners on the plan and the same two corners on the new scan.
struct AlignmentSheet: View {
    @ObservedObject var model: RoomScanModel
    @Environment(\.dismiss) private var dismiss
    @State private var frame = ""
    @State private var ref1 = ""
    @State private var ref2 = ""
    @State private var other1 = ""
    @State private var other2 = ""
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("Choose two corners you can find on both: for example two outside corners of the house, "
                         + "far apart. Pick each on the plan and on the new scan.")
                        .font(.footnote)
                }
                Picker("Scan session", selection: $frame) {
                    ForEach(model.pendingFrames, id: \.self) { f in Text(roomsLabel(f)).tag(f) }
                }
                Section("First point") {
                    cornerPicker("On the plan", model.referenceCorners, $ref1)
                    cornerPicker("On the new scan", model.pendingCorners(frame: frame), $other1)
                }
                Section("Second point") {
                    cornerPicker("On the plan", model.referenceCorners, $ref2)
                    cornerPicker("On the new scan", model.pendingCorners(frame: frame), $other2)
                }
                if let error { Section { Text(error).foregroundStyle(.red) } }
                Button("Align") { align() }.disabled([ref1, ref2, other1, other2].contains(""))
            }
            .navigationTitle("Align a scan")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .onAppear { frame = model.pendingFrames.first ?? "" }
        }
    }

    private func roomsLabel(_ f: String) -> String {
        model.pendingRooms.filter { $0.frame == f }.map { "\($0.roomID) \($0.name)" }.joined(separator: ", ")
    }

    private func cornerPicker(_ title: String, _ corners: [RoomScanModel.Corner], _ sel: Binding<String>) -> some View {
        Picker(title, selection: sel) {
            Text("Choose").tag("")
            ForEach(corners) { Text($0.label).tag($0.label) }
        }
    }

    private func align() {
        let refs = Dictionary(model.referenceCorners.map { ($0.label, $0.point) }, uniquingKeysWith: { a, _ in a })
        let others = Dictionary(model.pendingCorners(frame: frame).map { ($0.label, $0.point) },
                                uniquingKeysWith: { a, _ in a })
        guard let r1 = refs[ref1], let r2 = refs[ref2], let o1 = others[other1], let o2 = others[other2] else { return }
        let pairs = [ReferencePair(label: "Point 1", reference: r1, other: o1),
                     ReferencePair(label: "Point 2", reference: r2, other: o2)]
        if let e = model.align(frame: frame, pairs: pairs) { error = e } else { dismiss() }
    }
}

#if canImport(RoomPlan)
/// Hosts Apple's RoomCaptureView (UIKit) in SwiftUI.
struct RoomCaptureContainer: UIViewRepresentable {
    let controller: RoomCaptureController
    func makeUIView(context: Context) -> RoomCaptureView { controller.captureView }
    func updateUIView(_ uiView: RoomCaptureView, context: Context) {}
}

/// Owns the RoomCaptureView and its session for one screen presentation, so rooms scanned one after another stay in
/// one AR session (one frame). Delegate of both the view (final processed room) and the session (live updates).
@MainActor
final class RoomCaptureController: NSObject, RoomCaptureViewDelegate, RoomCaptureSessionDelegate {
    let captureView: RoomCaptureView
    var onLiveUpdate: ((String) -> Void)?
    var onFinished: ((CapturedRoom?, Error?) -> Void)?
    private var cancelled = false

    override init() {
        captureView = RoomCaptureView(frame: .zero)
        super.init()
        captureView.delegate = self
        captureView.captureSession.delegate = self
    }

    // RoomCaptureViewDelegate inherits NSCoding. Not used.
    required init?(coder: NSCoder) { return nil }
    nonisolated func encode(with coder: NSCoder) {}

    /// The session's AR session, for high-resolution photos during a scan (PhotoCaptureView).
    var arSession: ARSession { captureView.captureSession.arSession }

    func start() {
        cancelled = false
        captureView.captureSession.run(configuration: RoomCaptureSession.Configuration())
    }

    /// Finish this room but keep the AR session running for the next room (iOS 17).
    func stop() { captureView.captureSession.stop(pauseARSession: false) }

    func cancel() {
        cancelled = true
        captureView.captureSession.stop(pauseARSession: false)
    }

    /// Leaving the screen: stop everything.
    func end() {
        cancelled = true
        captureView.captureSession.stop()
    }

    // MARK: RoomCaptureViewDelegate

    nonisolated func captureView(shouldPresent roomDataForProcessing: CapturedRoomData, error: Error?) -> Bool {
        true
    }

    nonisolated func captureView(didPresent processedResult: CapturedRoom, error: Error?) {
        Task { @MainActor in
            guard !self.cancelled else { return }
            self.onFinished?(processedResult, error)
        }
    }

    // MARK: RoomCaptureSessionDelegate

    nonisolated func captureSession(_ session: RoomCaptureSession, didUpdate room: CapturedRoom) {
        let text = RoomPlanAdapter.summary(room)
        Task { @MainActor in self.onLiveUpdate?(text) }
    }

    nonisolated func captureSession(_ session: RoomCaptureSession, didEndWith data: CapturedRoomData, error: Error?) {
        guard let error else { return }
        Task { @MainActor in
            guard !self.cancelled else { return }
            self.onFinished?(nil, error)
        }
    }
}
#endif
#endif
