import Foundation

// The visit being captured, as one value, and the changes that build it. Lead-owned integration contract:
// - screens (Agent C) and capture (Agent B) only ever send `VisitChange`s,
// - the store (Agent A) journals each change to disk before applying it, and replays them after a crash,
// - the checklist and review gate (Agent E) read the `VisitDraft`,
// - the package assembler (Agent A) turns a sealed draft into package files.

public struct ProjectRef: Codable, Equatable, Sendable {
    /// Hub's ten-digit project number. nil for a visit started on site from an address, linked later.
    public var projectNumber: String?
    /// Street address of the property only.
    public var address: String
    public var jobType: JobType
    public init(projectNumber: String?, address: String, jobType: JobType) {
        self.projectNumber = projectNumber; self.address = address; self.jobType = jobType
    }
}

public struct EngineerRef: Codable, Equatable, Sendable {
    public var engineerID: String
    public var name: String
    public init(engineerID: String, name: String) { self.engineerID = engineerID; self.name = name }
    enum CodingKeys: String, CodingKey { case engineerID = "engineer_id", name }
}

public enum VisitState: String, Codable, Sendable {
    case inProgress = "in_progress"
    /// Review gate passed. Nothing may change; a correction is a new visit.
    case sealed
}

/// One checklist item as downloaded (standard + plan gen question + Fable), before capture.
public struct ChecklistEntry: Codable, Equatable, Sendable {
    public var id: String
    public var source: ChecklistFile.Source
    public var section: String
    public var title: String
    public var `where`: String?
    public var how: ChecklistFile.How
    /// Package field names this item asks for, e.g. ["width_in", "spacing_in"].
    public var values: [String]
    public var why: String?
    public var required: Bool
    /// For "R if present" items: closing as "not present" is a valid reason.
    public var requiredIfPresent: Bool
    /// Also asked by plan gen or Fable (de-duplicated onto this item).
    public var alsoAskedBy: [ChecklistFile.Source]
    /// For plan gen items: the question key.
    public var questionKey: String?
    /// Set when the visit mode made this item optional (then `required` is false). Nil otherwise, and in visits
    /// saved before modes existed. Only `VisitModeRules.apply` writes it.
    public var modeScope: ModeScope?
    public init(id: String, source: ChecklistFile.Source, section: String, title: String, where: String? = nil,
                how: ChecklistFile.How, values: [String] = [], why: String? = nil, required: Bool,
                requiredIfPresent: Bool = false, alsoAskedBy: [ChecklistFile.Source] = [], questionKey: String? = nil,
                modeScope: ModeScope? = nil) {
        self.id = id; self.source = source; self.section = section; self.title = title; self.where = `where`
        self.how = how; self.values = values; self.why = why; self.required = required
        self.requiredIfPresent = requiredIfPresent; self.alsoAskedBy = alsoAskedBy; self.questionKey = questionKey
        self.modeScope = modeScope
    }
}

/// What the engineer recorded against a checklist item.
public struct ItemProgress: Codable, Equatable, Sendable {
    public var status: ChecklistFile.Status
    public var reason: String?
    public var captures: [String]
    /// Set only while the item is closed by drawing pins (status `closedWithReason`, the reason written from the
    /// pins): the pins that closed it. Nil otherwise. Only `PinClosing` (VisitFlow/DrawingPins.swift) writes it.
    public var closedByPins: [String]?
    public init(status: ChecklistFile.Status = .notDone, reason: String? = nil, captures: [String] = [],
                closedByPins: [String]? = nil) {
        self.status = status; self.reason = reason; self.captures = captures; self.closedByPins = closedByPins
    }
}

/// Everything captured in one visit. Values only; files (photos, audio, scans) live in the visit folder and are
/// referenced by ID.
public struct VisitDraft: Codable, Equatable, Sendable {
    public var visitID: String
    public var project: ProjectRef
    public var engineer: EngineerRef
    public var replaces: String?
    public var state: VisitState
    public var startedAt: String
    public var endedAt: String?
    public var arrivalGPS: GPSFix?
    public var arrivalGPSNullReason: String?
    /// When the arrival was recorded (shown on the Arrive step; the package has `started_at`). Nil in drafts saved by
    /// older builds.
    public var arrivalAt: String?
    public var device: Manifest.Device
    public var standinsActive: [String]

    public var checklist: [ChecklistEntry]
    public var standardListVersion: String
    public var fable: ChecklistFile.Fable
    public var questions: SiteQuestionSet?
    public var progress: [String: ItemProgress]
    public var answers: [SiteAnswer]

    public var floorplan: FloorplanFile
    public var structure: StructureFile
    public var site: SiteFile
    public var measurements: MeasurementsFile
    public var photos: [PhotoMeta]
    public var notes: [NoteMeta]
    /// Room IDs that have a saved scan (scans/R-n.usdz + .json in the visit folder).
    public var scannedRooms: [String]
    /// Capture bookkeeping owned by the FloorPlan/capture code (room frames, origin, floor alignments, scan-surface to
    /// element ID map, tape-check end points). Opaque here; journaled like every other change so a crash can't lose it.
    /// Not written into the package.
    public var captureState: JSONValue?
    /// What kind of visit this is (see VisitMode.swift). Nil in visits saved before modes existed = a full visit;
    /// read it through `mode`. Changed only by `VisitChange.setVisitMode`, which also re-scopes the checklist.
    public var visitMode: VisitMode?
    /// Drawing pins (see DrawingPins.swift). Nil in visits with no pin yet; read them through `pins`.
    public var drawingPins: DrawingPinsDraft?
    /// Framing placed on the plan (FramingPlan.swift), written to `framing_plan.json`. Nil in visits saved before it
    /// existed; read through `runs` and `sketches`.
    public var framingRuns: [Record<FramingRunValues>]?
    /// Rooms drawn by hand on the not-to-scale sketch grid (floors without a scan).
    public var sketchRooms: [Record<SketchRoomValues>]?
    /// Runs whose scanned room was taken off the plan after they were placed: shown in the review as "check it".
    /// A run leaves the list when the engineer places it again or deletes it. Not written into the package.
    public var framingToCheck: [String]?
    /// v2 mesh scans (files at meshes/MESH-n.usdz + .ply in the visit folder). Empty in a v1 draft.
    @EmptyIfMissing public var meshes: [MeshMeta]
    /// v2 video segments (files at video/VID-n.mov + .poses.jsonl). Empty in a v1 draft.
    @EmptyIfMissing public var videos: [VideoMeta]
    /// v2 scan frames (each AR session's coordinate frame and its tie to a building). nil in a v1 draft.
    public var scanFrames: ScanFramesFile?
    /// v2 scan_pose + position (with their null reasons) of photos and notes, by photo / note ID. Written into
    /// capture_v2.json, never into the photo or note JSON (D-30). Empty in a v1 draft.
    @EmptyMapIfMissing public var v2Positions: [String: V2Position]
    /// D-PG-9: facts for the plan generator that the v0.1 records have no field for (wall line, tape-check corners,
    /// member use and ends, chimney point), by record ID. Written into plangen_fields.json, never into the v0.1
    /// files. nil in visits saved before it existed.
    public var plangen: PlangenFields?

    public init(visitID: String, project: ProjectRef, engineer: EngineerRef, replaces: String? = nil,
                startedAt: String, device: Manifest.Device, standinsActive: [String], checklist: [ChecklistEntry],
                standardListVersion: String, fable: ChecklistFile.Fable, questions: SiteQuestionSet?) {
        let pn = project.projectNumber ?? ""
        self.visitID = visitID; self.project = project; self.engineer = engineer; self.replaces = replaces
        self.state = .inProgress; self.startedAt = startedAt; self.endedAt = nil; self.arrivalGPS = nil
        self.arrivalGPSNullReason = nil; self.device = device; self.standinsActive = standinsActive
        self.checklist = checklist; self.standardListVersion = standardListVersion; self.fable = fable
        self.questions = questions; self.progress = [:]; self.answers = []
        self.floorplan = FloorplanFile(projectNumber: pn, visitID: visitID)
        self.structure = StructureFile(projectNumber: pn, visitID: visitID)
        self.site = SiteFile(projectNumber: pn, visitID: visitID)
        self.measurements = MeasurementsFile(projectNumber: pn, visitID: visitID)
        self.photos = []; self.notes = []; self.scannedRooms = []; self.captureState = nil
        self.visitMode = nil
        self.drawingPins = nil
        self.meshes = []; self.videos = []; self.scanFrames = nil; self.v2Positions = [:]
    }

    /// Take a deleted photo or note ID out of everything that names it.
    mutating func forgetMedia(_ id: String) {
        func clean<V>(_ list: inout [Record<V>]) {
            for i in list.indices {
                list[i].evidence.photos.removeAll { $0 == id }
                list[i].evidence.notes.removeAll { $0 == id }
            }
        }
        clean(&floorplan.buildings); clean(&floorplan.floors); clean(&floorplan.wallTypes); clean(&floorplan.walls)
        clean(&floorplan.openings); clean(&floorplan.rooms); clean(&structure.members); clean(&structure.foundations)
        clean(&structure.sheathing); clean(&structure.hardware); clean(&structure.chimneys); clean(&structure.roofing)
        clean(&structure.postSupports)
        clean(&site.groundSlopes); clean(&site.propertyLines); clean(&site.nearbyStructures); clean(&site.utilities)
        clean(&measurements.measurements)
        if var runs = framingRuns { clean(&runs); framingRuns = runs }
        site.yard.photos.removeAll { $0 == id }
        for i in answers.indices { answers[i].photos.removeAll { $0 == id } }
        for k in progress.keys { progress[k]?.captures.removeAll { $0 == id } }
        for i in notes.indices where notes[i].photoID == id { notes[i].photoID = nil }
        for i in (drawingPins?.pins ?? []).indices { drawingPins?.pins[i].photos.removeAll { $0 == id } }
    }

    /// An element was removed (by hand, or by a rescan): nothing in the framing plan may still point at it.
    /// A run of a removed member, and the bearing-wall run of a removed wall, go with it (they have no position of
    /// their own left to mean anything). A run placed in a removed room stays exactly where the engineer put it,
    /// loses the room link, and is listed in `framingToCheck`. Points are never moved.
    mutating func forgetFramingLinks(to id: String) {
        guard var runs = framingRuns else { return }
        runs.removeAll { $0.values.memberID == id || $0.values.wallID == id }
        var check = framingToCheck ?? []
        for i in runs.indices where runs[i].values.roomID == id {
            runs[i].values.roomID = nil
            if !check.contains(runs[i].id) { check.append(runs[i].id) }
        }
        check.removeAll { c in !runs.contains { $0.id == c } }
        framingRuns = runs
        framingToCheck = check.isEmpty ? nil : check
    }

    /// Every element ID in the draft (walls, members, ...), for reference checks and pickers.
    public var allElementIDs: Set<String> {
        var s = Set<String>()
        s.formUnion(floorplan.buildings.map(\.id)); s.formUnion(floorplan.wallTypes.map(\.id))
        s.formUnion(floorplan.walls.map(\.id)); s.formUnion(floorplan.openings.map(\.id))
        s.formUnion(floorplan.rooms.map(\.id)); s.formUnion(structure.members.map(\.id))
        s.formUnion(structure.foundations.map(\.id)); s.formUnion(structure.sheathing.map(\.id))
        s.formUnion(structure.hardware.map(\.id)); s.formUnion(structure.chimneys.map(\.id))
        s.formUnion(structure.roofing.map(\.id)); s.formUnion(site.groundSlopes.map(\.id))
        s.formUnion(structure.postSupports.map(\.id))
        s.formUnion(site.propertyLines.map(\.id)); s.formUnion(site.nearbyStructures.map(\.id))
        s.formUnion(site.utilities.map(\.id)); s.formUnion(measurements.measurements.map(\.id))
        return s
    }
}

/// One change to a visit. The store writes each change to the journal on disk BEFORE applying it, so a crash never
/// loses a change the screen showed as saved. Files are saved first (atomically), then their change is journaled.
public enum VisitChange: Codable, Equatable, Sendable {
    case setArrival(gps: GPSFix?, nullReason: String?, at: String)
    case linkProject(projectNumber: String)
    case upsertBuilding(Record<BuildingValues>)
    case upsertFloor(Record<FloorValues>)
    case upsertWallType(Record<WallTypeValues>)
    case upsertWall(Record<WallValues>)
    case upsertOpening(Record<OpeningValues>)
    case upsertRoom(Record<RoomValues>)
    case upsertMember(Record<MemberValues>)
    case upsertFoundation(Record<FoundationValues>)
    case upsertSheathing(Record<SheathingValues>)
    case upsertHardware(Record<HardwareValues>)
    case upsertChimney(Record<ChimneyValues>)
    case upsertRoofing(Record<RoofingValues>)
    case upsertPostSupport(Record<PostSupportValues>)
    case upsertGroundSlope(Record<GroundSlopeValues>)
    case upsertPropertyLine(Record<PropertyLineValues>)
    case upsertNearbyStructure(Record<NearbyStructureValues>)
    case upsertUtility(Record<UtilityValues>)
    case upsertMeasurement(Record<MeasurementValues>)
    case setYard(Yard)
    /// Remove an element the engineer added by mistake (before sealing only).
    case removeElement(id: String)
    /// A photo whose image file is already saved in the visit folder.
    case addPhoto(PhotoMeta)
    case addNote(NoteMeta)
    /// Delete a photo taken by mistake (before sealing). Its ID is also taken out of every record, answer, the yard
    /// and checklist captures that named it. The image file stays in the visit folder (never deleted silently) but is
    /// no longer referenced, so it is not packaged.
    case removePhoto(id: String)
    /// Delete a voice note recorded by mistake (before sealing), the same way.
    case removeNote(id: String)
    /// A room scan whose files are already saved; the merged plan comes as upserts.
    case addRoomScan(roomID: String)
    /// Replace the capture bookkeeping (see VisitDraft.captureState).
    case setCaptureState(JSONValue)
    /// v2: a mesh scan whose .usdz and .ply are already saved.
    case addMesh(MeshMeta)
    /// v2: a video segment whose .mov and pose log are complete.
    case addVideo(VideoMeta)
    /// v2: replace the visit's scan frames (ScanFrameRegistry's file).
    case setScanFrames(ScanFramesFile)
    /// v2: discard a mesh scan before sealing (its files become orphans; recovery lists them).
    case removeMesh(id: String)
    /// v2: scan_pose + position of a photo or note (journaled right after its addPhoto / addNote).
    case setV2Position(recordID: String, V2Position)
    case setItemProgress(itemID: String, progress: ItemProgress)
    case answerQuestion(SiteAnswer)
    case seal(endedAt: String)
    /// Choose or change the visit mode. Items move between required and optional (`VisitModeRules.apply`); nothing
    /// captured is deleted, and what the engineer recorded against an item stays.
    case setVisitMode(VisitMode)
    /// Add or change a drawing pin, with the drawing it is on. A place outside the page is refused: a pin is only
    /// ever where the engineer tapped.
    case upsertPin(DrawingPin, drawing: PinnedDrawing)
    /// Delete a pin. Its number is not given again.
    case removePin(id: String)
    /// Place (or move) a framing run on the plan. The member's sizes are not touched.
    case upsertFramingRun(Record<FramingRunValues>)
    case removeFramingRun(id: String)
    /// A room drawn on the sketch grid. Removing one keeps the runs drawn in it (they lose the link only).
    /// D-PG-9: set (or, with nil, clear) a plan generator fact of one record.
    case setWallLine(wallID: String, WallLineInfo?)
    case setTapeCorners(measurementID: String, TapeCorners?)
    case setMemberPlanInfo(memberID: String, MemberPlanInfo?)
    case setChimneyPoint(chimneyID: String, ChimneyPlanPoint?)
    case upsertSketchRoom(Record<SketchRoomValues>)
    case removeSketchRoom(id: String)

    /// Apply to a draft. Pure: no I/O. Sealed drafts accept nothing.
    public func apply(to d: inout VisitDraft) throws {
        // A sealed visit accepts only a project link (a visit started from an address may be sealed before linking).
        if d.state != .inProgress {
            // Only a first link: a sealed visit already linked to a project can never move to another one.
            guard case .linkProject = self, d.project.projectNumber == nil else { throw VisitChangeError.visitSealed }
        }
        func up<V>(_ list: inout [Record<V>], _ r: Record<V>) {
            if let i = list.firstIndex(where: { $0.id == r.id }) { list[i] = r } else { list.append(r) }
        }
        switch self {
        case .setArrival(let gps, let reason, let at):
            d.arrivalGPS = gps; d.arrivalGPSNullReason = gps == nil ? reason : nil; d.arrivalAt = at
        case .linkProject(let pn):
            guard Identifiers.isProjectNumber(pn) else { throw VisitChangeError.badProjectNumber }
            d.project.projectNumber = pn
            d.floorplan.projectNumber = pn; d.structure.projectNumber = pn
            d.site.projectNumber = pn; d.measurements.projectNumber = pn
        case .upsertBuilding(let r): up(&d.floorplan.buildings, r)
        case .upsertFloor(let r):
            // Floors are keyed by building + floor name.
            if let i = d.floorplan.floors.firstIndex(where: { $0.id == r.id && $0.values.buildingID == r.values.buildingID }) {
                d.floorplan.floors[i] = r
            } else { d.floorplan.floors.append(r) }
        case .upsertWallType(let r): up(&d.floorplan.wallTypes, r)
        case .upsertWall(let r):
            if r.values.status == .toBeRemoved && r.values.removalSource == nil {
                throw VisitChangeError.removalNeedsSource
            }
            up(&d.floorplan.walls, r)
            // A wall that is not (or no longer) confirmed bearing can't stay on the framing plan as a bearing wall.
            if r.values.bearing != true { d.framingRuns?.removeAll { $0.values.wallID == r.id } }
        case .upsertOpening(let r): up(&d.floorplan.openings, r)
        case .upsertRoom(let r): up(&d.floorplan.rooms, r)
        case .upsertMember(let r): up(&d.structure.members, r)
        case .upsertFoundation(let r): up(&d.structure.foundations, r)
        case .upsertSheathing(let r): up(&d.structure.sheathing, r)
        case .upsertHardware(let r): up(&d.structure.hardware, r)
        case .upsertChimney(let r): up(&d.structure.chimneys, r)
        case .upsertRoofing(let r): up(&d.structure.roofing, r)
        case .upsertPostSupport(let r): up(&d.structure.postSupports, r)
        case .upsertGroundSlope(let r): up(&d.site.groundSlopes, r)
        case .upsertPropertyLine(let r): up(&d.site.propertyLines, r)
        case .upsertNearbyStructure(let r): up(&d.site.nearbyStructures, r)
        case .upsertUtility(let r): up(&d.site.utilities, r)
        case .upsertMeasurement(let r): up(&d.measurements.measurements, r)
        case .setYard(let y): d.site.yard = y
        case .removeElement(let id):
            d.floorplan.buildings.removeAll { $0.id == id }; d.floorplan.floors.removeAll { $0.id == id }
            d.floorplan.wallTypes.removeAll { $0.id == id }; d.floorplan.walls.removeAll { $0.id == id }
            d.floorplan.openings.removeAll { $0.id == id }; d.floorplan.rooms.removeAll { $0.id == id }
            d.structure.members.removeAll { $0.id == id }; d.structure.foundations.removeAll { $0.id == id }
            d.structure.sheathing.removeAll { $0.id == id }; d.structure.hardware.removeAll { $0.id == id }
            d.structure.chimneys.removeAll { $0.id == id }; d.structure.roofing.removeAll { $0.id == id }
            d.structure.postSupports.removeAll { $0.id == id }
            d.site.groundSlopes.removeAll { $0.id == id }; d.site.propertyLines.removeAll { $0.id == id }
            d.site.nearbyStructures.removeAll { $0.id == id }; d.site.utilities.removeAll { $0.id == id }
            d.measurements.measurements.removeAll { $0.id == id }
            d.forgetFramingLinks(to: id)
            d.plangen?.forget(id)
        case .addPhoto(let p):
            if let i = d.photos.firstIndex(where: { $0.id == p.id }) { d.photos[i] = p } else { d.photos.append(p) }
        case .addNote(let n):
            if let i = d.notes.firstIndex(where: { $0.id == n.id }) { d.notes[i] = n } else { d.notes.append(n) }
        case .removePhoto(let id):
            d.photos.removeAll { $0.id == id }
            d.forgetMedia(id)
        case .removeNote(let id):
            d.notes.removeAll { $0.id == id }
            d.forgetMedia(id)
        case .addRoomScan(let roomID):
            if !d.scannedRooms.contains(roomID) { d.scannedRooms.append(roomID) }
        case .setCaptureState(let v): d.captureState = v
        case .addMesh(let m):
            if let i = d.meshes.firstIndex(where: { $0.id == m.id }) { d.meshes[i] = m } else { d.meshes.append(m) }
        case .addVideo(let v):
            if let i = d.videos.firstIndex(where: { $0.id == v.id }) { d.videos[i] = v } else { d.videos.append(v) }
        case .setScanFrames(let f): d.scanFrames = f
        case .removeMesh(let id): d.meshes.removeAll { $0.id == id }
        case .setV2Position(let id, let v): d.v2Positions[id] = v
        case .setItemProgress(let id, let p): d.progress[id] = p
        case .answerQuestion(let a):
            if let i = d.answers.firstIndex(where: { $0.key == a.key }) { d.answers[i] = a } else { d.answers.append(a) }
        case .seal(let at):
            // A clock moved backwards must not produce a visit that ends before it started.
            if let end = Timestamps.date(at), let start = Timestamps.date(d.startedAt), end < start {
                throw VisitChangeError.endBeforeStart
            }
            d.endedAt = at; d.state = .sealed
        case .setVisitMode(let mode):
            d.visitMode = mode
            d.checklist = VisitModeRules.apply(mode, jobType: d.project.jobType, to: d.checklist)
        case .upsertPin(let pin, let drawing):
            guard pin.isOnPage, pin.drawingFileID == drawing.fileID else { throw VisitChangeError.pinOutsidePage }
            var state = d.drawingPins ?? DrawingPinsDraft()
            if let i = state.pins.firstIndex(where: { $0.id == pin.id }) { state.pins[i] = pin } else { state.pins.append(pin) }
            if let i = state.drawings.firstIndex(where: { $0.fileID == drawing.fileID }) { state.drawings[i] = drawing }
            else { state.drawings.append(drawing) }
            state.lastNumber = max(state.lastNumber, pin.number)
            d.drawingPins = state
        case .removePin(let id):
            d.drawingPins?.pins.removeAll { $0.id == id }
        case .upsertFramingRun(let r):
            var runs = d.runs
            up(&runs, r)
            d.framingRuns = runs
            d.framingToCheck?.removeAll { $0 == r.id }
        case .removeFramingRun(let id):
            d.framingRuns?.removeAll { $0.id == id }
            d.framingToCheck?.removeAll { $0 == id }
        case .setWallLine(let id, let v):
            var f = d.plangen ?? PlangenFields(); f.walls[id] = v; d.plangen = f.isEmpty ? nil : f
        case .setTapeCorners(let id, let v):
            var f = d.plangen ?? PlangenFields(); f.tapeChecks[id] = (v?.isEmpty ?? true) ? nil : v
            d.plangen = f.isEmpty ? nil : f
        case .setMemberPlanInfo(let id, let v):
            var f = d.plangen ?? PlangenFields(); f.members[id] = (v?.isEmpty ?? true) ? nil : v
            d.plangen = f.isEmpty ? nil : f
        case .setChimneyPoint(let id, let v):
            var f = d.plangen ?? PlangenFields(); f.chimneys[id] = v; d.plangen = f.isEmpty ? nil : f
        case .upsertSketchRoom(let r):
            var rooms = d.sketches
            up(&rooms, r)
            d.sketchRooms = rooms
        case .removeSketchRoom(let id):
            d.sketchRooms?.removeAll { $0.id == id }
            for i in (d.framingRuns ?? []).indices where d.framingRuns?[i].values.sketchRoomID == id {
                d.framingRuns?[i].values.sketchRoomID = nil
            }
        }
    }
}

public enum VisitChangeError: Error, Equatable, Sendable {
    case visitSealed
    case badProjectNumber
    case removalNeedsSource
    /// The end time is before the start time (the device clock moved backwards).
    case endBeforeStart
    /// A drawing pin whose place is not on the page (or that names another drawing than the one given).
    case pinOutsidePage
}
