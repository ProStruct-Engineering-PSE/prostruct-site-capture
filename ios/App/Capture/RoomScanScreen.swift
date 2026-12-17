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
    /// UX-C5: leaving ends the AR session; asked first once a room was scanned here.
    @State private var confirmLeave = false
    /// Cancel during a scan throws away the room being scanned; asked first.
    @State private var confirmCancelScan = false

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
                .navigationTitle("Rooms – \(CaptureNames.floor(model.floor))")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        if model.phase != .scanning && model.phase != .processing {
                            Button("Done") {
                                if model.hasScannedInThisSession { confirmLeave = true } else { leave() }
                            }
                            .font(.headline)
                            .accessibilityHint("Leaves room scanning")
                        }
                    }
                }
                .alert("Leave room scanning?", isPresented: $confirmLeave) {
                    Button("Leave", role: .destructive) { leave() }
                    Button("Stay", role: .cancel) {}
                } message: {
                    Text("Leaving ends this scanning session. Rooms scanned later must be lined up by hand with two "
                         + "corners. Leave?" + (model.hasOpenQuestions
                            ? "\n\nQuestions on this screen stay open: you can answer them next time." : ""))
                }
                .sheet(isPresented: $model.showAlignment) { AlignmentSheet(model: model) }
                .sheet(item: $model.gapToAnswer) { gap in GapAnswerSheet(model: model, gap: gap) }
        }
    }

    private func leave() { model.end(); onDone() }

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
                Section {
                    Label(message, systemImage: model.messageIsError ? "exclamationmark.triangle.fill"
                                                                     : "checkmark.circle.fill")
                        .foregroundStyle(model.messageIsError ? Brand.error : Color.primary)
                        .accessibilityLabel((model.messageIsError ? "Problem: " : "") + message)
                }
            }
            nextRoom
            checks
            if !model.pendingRooms.isEmpty {
                Section {
                    ForEach(model.pendingRooms, id: \.roomID) { r in
                        Label("\(r.name): scanned in another session, not on the plan yet",
                              systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(Brand.warning)
                    }
                    Button("Line up with two corners") { model.showAlignment = true }
                        .buttonStyle(.brandPrimary)
                } header: { Text("Not on the plan yet") }
            }
            Section("Plan") {
                PlanPreview(walls: model.floorWalls, openings: model.floorOpenings, rooms: model.floorRooms)
                    .frame(height: 320)
                Text(model.foundSummary).font(.callout)
            }
            if !model.floorWalls.isEmpty {
                Section {
                    Text("Pick the corner the whole building is measured from. x runs along the wall you pick. "
                         + "Top, bottom, left and right are as drawn on the plan above.")
                        .font(.callout).foregroundStyle(.secondary)
                    let names = model.wallNames
                    ForEach(model.floorWalls, id: \.id) { w in
                        let ends = CaptureNames.ends(of: w.values)
                        Menu(names[w.id] ?? "A wall") {
                            Button("Corner at its \(ends.start), x runs "
                                   + CaptureNames.direction(from: w.values.start, to: w.values.end)) {
                                model.setOrigin(wallID: w.id, end: .start)
                            }
                            Button("Corner at its \(ends.end), x runs "
                                   + CaptureNames.direction(from: w.values.end, to: w.values.start)) {
                                model.setOrigin(wallID: w.id, end: .end)
                            }
                        }
                        .frame(minHeight: 44)
                    }
                } header: { Text("Where the building is measured from") }
            }
            if !model.warnings.isEmpty {
                Section("Check") {
                    ForEach(model.warnings, id: \.self) {
                        Label($0, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Brand.warning)
                    }
                }
            }
        }
    }

    /// UX-C5: the next room's name is chosen for every scan (never a leftover "Kitchen"), from names not used yet on
    /// this floor or typed. Rooms already scanned can be scanned again.
    private var nextRoom: some View {
        Section {
            let suggestions = model.nameSuggestions
            Text(model.hasScannedInThisSession ? "Which room next?" : "Which room are you scanning?")
                .font(.headline)
            if !suggestions.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 8)], spacing: 8) {
                    ForEach(suggestions, id: \.self) { name in
                        let chosen = model.newName == name
                        Button { model.newName = name } label: {
                            Text(name).frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.bordered)
                        .tint(chosen ? Brand.accent : Color.secondary)
                        .overlay {
                            if chosen {
                                RoundedRectangle(cornerRadius: 8).stroke(Brand.accent, lineWidth: 2)
                            }
                        }
                        .accessibilityAddTraits(chosen ? .isSelected : [])
                    }
                }
                .padding(.vertical, 4)
            }
            TextField("Or type a room name", text: $model.newName)
                .textInputAutocapitalization(.words)
                .frame(minHeight: 44)
            if let problem = model.newNameProblem {
                Text(problem).font(.callout).foregroundStyle(Brand.error)
                if let other = model.numberedNewName {
                    Button("Use “\(other)”") { model.newName = other }.buttonStyle(.bordered)
                }
            }
            Button {
                model.startNewScan()
            } label: {
                Label(model.trimmedNewName.isEmpty ? "Choose a room name first" : "Scan \(model.trimmedNewName)",
                      systemImage: "camera.metering.matrix")
            }
            .buttonStyle(.brandPrimary)
            .disabled(!model.canStartNewScan)
            .accessibilityIdentifier("start-room-scan")
            Text("Scan connected rooms one after another without leaving this screen, so they line up. "
                 + RoomOverlap.scanHint)
                .font(.callout).foregroundStyle(.secondary)
            if !model.redoChoices.isEmpty {
                DisclosureGroup("Scan a room again") {
                    ForEach(model.redoChoices, id: \.id) { r in
                        Button("Rescan \(model.redoLabel(r))") { model.startRedo(r) }
                            .frame(minHeight: 44)
                    }
                }
            }
        }
    }

    /// A2-A4: questions the engineer must answer about the scanned rooms and the origin.
    @ViewBuilder private var checks: some View {
        if !model.overlapQuestions.isEmpty {
            Section("Same space?") {
                ForEach(model.overlapQuestions) { q in
                    Text("\(q.roomName) covers the same floor as \(q.otherName) (about \(q.percent)% of the smaller "
                         + "room). Which is it?")
                    Button("One open space: \(q.otherName) and \(q.roomName) together") { model.answerOverlap(q, .openSpace) }
                    Button("A rescan of \(q.otherName): replace the old scan") { model.answerOverlap(q, .redo) }
                    Button("Two separate rooms") { model.answerOverlap(q, .separate) }
                }
            }
        }
        if !model.openGaps.isEmpty {
            Section {
                Text("A wall is never drawn in for you. Rescan, tape it, mark it as an open side, or give a reason.")
                    .font(.callout).foregroundStyle(.secondary)
                ForEach(model.openGaps) { g in
                    Button { model.gapToAnswer = g } label: {
                        HStack {
                            Text(model.gapText(g)).multilineTextAlignment(.leading)
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(.secondary).accessibilityHidden(true)
                        }
                    }
                    .accessibilityHint("Opens the choices for this gap")
                }
            } header: { Text("Room outline not closed") }
        }
        if !model.openFurniture.isEmpty {
            Section("May be furniture") {
                ForEach(model.openFurniture) { f in
                    Text(model.furnitureText(f))
                    HStack(spacing: 12) {
                        Button("Keep as a wall") { model.answerFurniture(f, .keep) }
                            .buttonStyle(.bordered).controlSize(.large)
                        Button("Remove", role: .destructive) { model.answerFurniture(f, .remove) }
                            .buttonStyle(.bordered).controlSize(.large)
                    }
                }
            }
        }
        if !model.originProblems.isEmpty {
            Section("Check where the building is measured from") {
                ForEach(model.originProblems, id: \.self) {
                    Label($0, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Brand.warning)
                }
                if let w = model.setupWords, !w.origin.trimmingCharacters(in: .whitespaces).isEmpty {
                    Text("Building setup: " + model.readable("\(w.origin); x \(w.xAxis); y \(w.yAxis)")).font(.callout)
                } else {
                    Text("The building setup corner isn't written yet. Pick a corner below, or write it in Building setup.")
                        .font(.callout).foregroundStyle(Brand.warning)
                }
                if let w = model.plannedWords {
                    Text("Planned before: " + model.readable("\(w.origin); x \(w.xAxis)")).font(.callout).foregroundStyle(.secondary)
                }
                Text("Move the corner with the walls below if needed, then:").font(.callout).foregroundStyle(.secondary)
                Button("The corner on the plan is the building setup corner") { model.confirmOrigin(.matchesBuildingSetup) }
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
                .accessibilityLabel("Room scan camera view")
            VStack(spacing: 8) {
                Text("Scanning \(model.target.name)").font(.headline)
                    .padding(.horizontal, 12).padding(.vertical, 6).background(.thinMaterial, in: Capsule())
                if !model.liveSummary.isEmpty {
                    Text(model.liveSummary).font(.callout).padding(.horizontal, 12).padding(.vertical, 6)
                        .background(.thinMaterial, in: Capsule())
                }
                if model.phase == .processing {
                    ProgressView("Processing the scan…").padding().background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))
                } else {
                    // B7 (layout only): "Done scanning Living room / Dining room" didn't fit next to Cancel and Photo
                    // on an iPhone in portrait. Done goes on its own line when needed; large buttons for gloved hands.
                    ViewThatFits(in: .horizontal) {
                        HStack {
                            cancelButton
                            photoButton
                            doneButton
                        }
                        VStack(spacing: 8) {
                            doneButton
                            HStack {
                                cancelButton
                                photoButton
                            }
                        }
                    }
                    .controlSize(.large)
                }
            }
            .padding(.horizontal)
            .padding(.bottom, 24)
        }
        .confirmationDialog("Stop scanning \(model.target.name)?", isPresented: $confirmCancelScan,
                            titleVisibility: .visible) {
            Button("Stop, don't save this scan", role: .destructive) { model.cancelScan() }
            Button("Keep scanning", role: .cancel) {}
        } message: {
            Text("What was scanned of this room so far is thrown away. Photos already taken are kept.")
        }
    }

    private var cancelButton: some View {
        Button("Cancel", role: .cancel) { confirmCancelScan = true }.buttonStyle(.bordered)
    }

    private var photoButton: some View {
        Button { model.takePhotoDuringScan() } label: { Label("Photo", systemImage: "camera") }
            .buttonStyle(.bordered)
            .accessibilityLabel("Take a photo")
    }

    private var doneButton: some View {
        Button("Done scanning \(model.target.name)") { model.finishScan() }.buttonStyle(.borderedProminent)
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
    /// The room being scanned (set when a scan starts).
    @Published private(set) var target: RoomTarget = .new(name: "")
    /// UX-C5: the name typed or picked for the next new room. Cleared after each saved scan, so every room is named.
    @Published var newName = ""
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
    var floorRooms: [Record<RoomValues>] { redoChoices }

    // MARK: plain names (UX-C7)

    /// Wall names for this floor: "Kitchen – top wall, 12' 4"".
    var wallNames: [String: String] { CaptureNames.walls(floorWalls, rooms: floorRooms) }
    func wallName(_ id: String) -> String { wallNames[id] ?? "A wall" }
    func roomName(_ id: String) -> String { CaptureNames.room(id, in: writer.draft, state: state) }

    /// "Bedroom", or "Bedroom (2nd)" when two rooms on the floor have the same name.
    func redoLabel(_ r: Record<RoomValues>) -> String {
        let same = redoChoices.filter { $0.values.name == r.values.name }
        guard same.count > 1, let i = same.firstIndex(where: { $0.id == r.id }) else { return r.values.name }
        return "\(r.values.name) (scanned \(Self.ordinal(i + 1)))"
    }
    static func ordinal(_ n: Int) -> String {
        switch n { case 1: return "first"; case 2: return "second"; case 3: return "third"; default: return "#\(n)" }
    }

    /// A3: "Kitchen: gap of about 3' 2" between Kitchen – top wall, 12' 4" and Kitchen – left wall, 9' 0"."
    func gapText(_ g: RoomGap) -> String {
        let room = roomName(g.roomID)
        let size = g.sizeText.prefix(1).uppercased() + g.sizeText.dropFirst()
        if let to = g.toWallID {
            return "\(room): \(size) between \(wallName(g.fromWallID)) and \(wallName(to))."
        }
        return "\(room): \(size) at one end of \(wallName(g.fromWallID)); it meets no other wall."
    }

    /// A3: a short, low scanned piece.
    func furnitureText(_ f: PossibleFurniture) -> String {
        let piece = f.wallID.map { wallName($0) } ?? "A scanned piece"
        return "\(piece) in \(roomName(f.roomID)) is \(Units.feetInches(f.lengthFt)) long and "
            + "\(Units.feetInches(f.heightFt)) high (the room is \(Units.feetInches(f.roomHeightFt)) high). "
            + "It may be furniture. Keep it as a wall, or remove it?"
    }

    /// Something on this screen still waits for an answer.
    var hasOpenQuestions: Bool {
        !overlapQuestions.isEmpty || !openGaps.isEmpty || !openFurniture.isEmpty || !originProblems.isEmpty
            || !pendingRooms.isEmpty
    }

    // MARK: next room name (UX-C5)

    /// Room names already on this floor of this building (scanned, or waiting to be lined up).
    var usedNames: [String] {
        redoChoices.map(\.values.name) + pendingRooms.filter { $0.floor == floor }.map(\.name)
    }
    var nameSuggestions: [String] { CaptureNames.roomSuggestions(used: usedNames, floor: floor) }
    var trimmedNewName: String { newName.trimmingCharacters(in: .whitespacesAndNewlines) }
    var newNameProblem: String? {
        guard !trimmedNewName.isEmpty, CaptureNames.isUsed(trimmedNewName, in: usedNames) else { return nil }
        return "There is already a \(trimmedNewName) on this floor. Use another name, or open “Scan a room again”."
    }
    var numberedNewName: String? {
        newNameProblem == nil ? nil : CaptureNames.numbered(trimmedNewName, used: usedNames)
    }
    var canStartNewScan: Bool { !trimmedNewName.isEmpty && newNameProblem == nil }

    func startNewScan() {
        guard canStartNewScan else { return }
        target = .new(name: trimmedNewName)
        startScan()
    }

    func startRedo(_ r: Record<RoomValues>) {
        target = .redo(roomID: r.id, name: r.values.name)
        startScan()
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
                let name = CaptureNames.photo(saved.id)
                liveSummary = (dark ? "\(name) saved, very dark. " : "\(name) saved. ") + liveSummary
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
        newName = ""
        CaptureEvents.record(.captureScanSaved, [
            "room_id": roomID, "floor_id": floor.rawValue, "walls": "\(room.walls.count)",
            "doors": "\(room.doors.count)", "windows": "\(room.windows.count)", "openings": "\(room.openings.count)",
            "aligned": aligned ? "true" : "false",
        ])
        // 3. Send. Until the new session is aligned, the room's previous scan (if any) stays on the plan.
        try send(plan)
        let name = target.name
        message = aligned ? "\(name) saved: \(RoomPlanAdapter.summary(room))."
            : "\(name) saved. It was scanned in a new session: line it up with two corners to put it on the plan."
        if let q = plan.overlaps.first {
            message = (message ?? "") + " \(q.roomName) covers the same floor as \(q.otherName): answer below."
        }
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
        revision += 1
        warnings = plan.warnings.map(warningText) + plan.scaleWarnings.map(tapeCheckText)
    }

    /// MergeWarning.message names rooms and walls by ID; the same sentences with names.
    private func warningText(_ w: MergeWarning) -> String {
        switch w {
        case .roomNotAligned(let r, _):
            return "\(roomName(r)) was scanned in another session and isn't lined up yet. Line it up with two corners."
        case .wallTooShort(let r, _): return "A very short wall piece in \(roomName(r)) was ignored as scan noise."
        case .openingWithoutWall(let r, _):
            return "A door or window in \(roomName(r)) isn't on any wall and was left out."
        case .openingPastWallEnd(_, let wall):
            return "A door or window runs past the end of \(wallName(wall)). Check the scan."
        }
    }

    private func tapeCheckText(_ id: String) -> String {
        guard let m = writer.draft.measurements.measurements.first(where: { $0.id == id }) else {
            return "A tape check no longer matches the plan after the new scan. Check it."
        }
        let length = m.values.lengthFt.map { " (\(Units.feetInches($0)))" } ?? ""
        return "The tape check from \(m.values.from) to \(m.values.to)\(length) no longer matches the plan after the "
            + "new scan. Check it."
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

    /// Plain wall names for every floor of this building, keyed by wall ID.
    var buildingWallNames: [String: String] {
        let walls = writer.draft.floorplan.walls.filter { $0.values.buildingID == buildingID }
        let rooms = writer.draft.floorplan.rooms.filter { state.roomBuildings[$0.id] == buildingID }
        var names: [String: String] = [:]
        for f in FloorID.allCases {
            names.merge(CaptureNames.walls(walls.filter { $0.values.floorID == f },
                                           rooms: rooms.filter { $0.values.floorID == f })) { a, _ in a }
        }
        return names
    }

    /// Display-only: the saved words keep wall IDs (plan gen reads them); the screen shows wall names.
    func readable(_ text: String) -> String {
        var out = text
        // Longest IDs first so "W-12" is not caught by "W-1".
        for (id, name) in buildingWallNames.sorted(by: { $0.key.count > $1.key.count }) {
            out = out.replacingOccurrences(of: "of wall \(id)", with: "of the \(name)")
                     .replacingOccurrences(of: "Along wall \(id)", with: "Along the \(name)")
                     .replacingOccurrences(of: "wall \(id)", with: name)
        }
        for room in writer.draft.floorplan.rooms.sorted(by: { $0.id.count > $1.id.count }) {
            out = out.replacingOccurrences(of: ", \(room.id)", with: "")
        }
        return out
    }

    func answerOverlap(_ q: RoomOverlap.Question, _ decision: RoomOverlap.Decision) {
        do {
            try send(try CapturePlanner.resolveOverlap(roomID: q.roomID, otherRoomID: q.otherRoomID, decision: decision,
                                                       in: writer.draft, engineerID: engineerID,
                                                       recordedAt: CaptureClock.now()))
            switch decision {
            case .openSpace: message = "\(q.roomName) is now part of \(q.otherName): one room."
            case .redo: message = "The old scan of \(q.otherName) was replaced by the new scan."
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
            message = c == .matchesBuildingSetup ? "Confirmed: the building is measured from the building setup corner."
                : "Saved in words on the building, with a note that it differs from the planned corner."
            messageIsError = false
        } catch MergeError.noBuildingSetup {
            show(error: "Write the corner in Building setup first, then confirm it here.")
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
            let ends = CaptureNames.ends(of: w.values)
            message = "The building is now measured from the \(end == .start ? ends.start : ends.end) of "
                + "\(wallName(wallID)). Every floor of the building uses it. If asked below, say whether this is the "
                + "building setup corner."
            messageIsError = false
        } catch {
            show(error: "That corner couldn't be used. Try another wall, or scan again.")
        }
    }

    // MARK: alignment (B-02)

    struct Corner: Hashable, Identifiable {
        /// Wall ID and end (never shown).
        var id: String
        /// What the engineer reads: "First floor: Kitchen – top wall, 12' 4", left end".
        var label: String
        var point: Vec2
    }

    /// Corners already on the plan (any floor of this building), in the reference frame.
    var referenceCorners: [Corner] {
        guard let building = state.buildings[buildingID], let origin = building.origin,
              let t = try? FloorPlanMerger.originTransform(origin, rooms: Array(state.rooms.values),
                                                           referenceFrame: building.referenceFrame,
                                                           frameTransforms: state.frameTransforms) else { return [] }
        let walls = writer.draft.floorplan.walls.filter { $0.values.buildingID == buildingID }
        let names = buildingWallNames
        return walls.flatMap { w in
            let ends = CaptureNames.ends(of: w.values)
            return [(w.values.start, ends.start, "start"), (w.values.end, ends.end, "end")].map { p, words, e in
                Corner(id: "\(w.id)|\(e)",
                       label: "\(CaptureNames.floor(w.values.floorID)): \(names[w.id] ?? "a wall"), \(words)",
                       point: t.inverse.apply(Vec2(WorldTransform.metres(fromFeet: p.xFt),
                                                   WorldTransform.metres(fromFeet: p.yFt))))
            }
        }
    }

    /// Corners of the rooms waiting for alignment, in their own frame.
    func pendingCorners(frame: String) -> [Corner] {
        pendingRooms.filter { $0.frame == frame }.flatMap { r in
            r.walls.enumerated().flatMap { i, w in
                let length = Units.feetInches(WorldTransform.feet(fromMetres: w.segment.length))
                return [Corner(id: "\(r.roomID)|\(i)|start", label: "\(r.name): wall \(i + 1) (\(length)), first end",
                               point: w.start),
                        Corner(id: "\(r.roomID)|\(i)|end", label: "\(r.name): wall \(i + 1) (\(length)), second end",
                               point: w.end)]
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
            message = "Lined up: the two corners agree within \(Units.inchesText(fit.maxResidualIn)). "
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
    @State private var tapedFt: Double?
    @State private var reason = "Furniture in the way"
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section { Text(model.gapText(gap)) }
                Section {
                    Button("I'll rescan this room") { answer(.rescan) }.frame(minHeight: 44)
                    Button("Open side: there is no wall here") { answer(.openSide) }.frame(minHeight: 44)
                }
                Section("Taped length") {
                    FeetInchesField("Length of the gap", value: $tapedFt)
                    Button("Save taped length") {
                        if let ft = tapedFt, ft > 0 { answer(.taped(lengthFt: ft)) } else {
                            error = "Type the taped length first, like 7' 1/2\"."
                        }
                    }
                    .frame(minHeight: 44)
                }
                Section("Reason") {
                    TextField("Why it can't be captured", text: $reason, axis: .vertical)
                    Button("Save reason") { answer(.reason(reason)) }.frame(minHeight: 44)
                }
                if let error {
                    Section { Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Brand.error) }
                }
            }
            .navigationTitle("Gap in the outline")
            .navigationBarTitleDisplayMode(.inline)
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
                }
                if model.pendingFrames.count > 1 {
                    Picker("Rooms to line up", selection: $frame) {
                        ForEach(model.pendingFrames, id: \.self) { f in Text(roomsLabel(f)).tag(f) }
                    }
                } else {
                    Section("Rooms to line up") { Text(roomsLabel(frame)) }
                }
                Section("First corner") {
                    cornerPicker("On the plan", model.referenceCorners, $ref1)
                    cornerPicker("On the new scan", model.pendingCorners(frame: frame), $other1)
                }
                Section("Second corner") {
                    cornerPicker("On the plan", model.referenceCorners, $ref2)
                    cornerPicker("On the new scan", model.pendingCorners(frame: frame), $other2)
                }
                if let error {
                    Section { Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Brand.error) }
                }
                Section {
                    Button("Line up") { align() }
                        .buttonStyle(.brandPrimary)
                        .disabled([ref1, ref2, other1, other2].contains(""))
                }
            }
            .navigationTitle("Line up a scan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .onAppear { frame = model.pendingFrames.first ?? "" }
            .onChange(of: frame) { _, _ in other1 = ""; other2 = "" }
        }
    }

    private func roomsLabel(_ f: String) -> String {
        model.pendingRooms.filter { $0.frame == f }.map(\.name).joined(separator: ", ")
    }

    private func cornerPicker(_ title: String, _ corners: [RoomScanModel.Corner], _ sel: Binding<String>) -> some View {
        Picker(title, selection: sel) {
            Text("Choose").tag("")
            ForEach(corners) { Text($0.label).tag($0.id) }
        }
        .pickerStyle(.navigationLink)
    }

    private func align() {
        let refs = Dictionary(model.referenceCorners.map { ($0.id, $0.point) }, uniquingKeysWith: { a, _ in a })
        let others = Dictionary(model.pendingCorners(frame: frame).map { ($0.id, $0.point) },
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
