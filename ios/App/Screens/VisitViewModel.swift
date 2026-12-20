import CaptureCore
import CaptureModels
import Foundation
import Observation
import VisitFlow

/// The open visit, for SwiftUI. Wraps the visit writer (CaptureCore's journaled session) and republishes the draft
/// after every change so screens update.
@MainActor
@Observable
final class VisitViewModel {
    let writer: VisitWriter
    unowned let app: AppModel
    private(set) var draft: VisitDraft
    /// Last error to show (plain English), or nil.
    var errorMessage: String?
    /// Title of that alert ("Couldn't save", "Can't mark done yet", ...).
    var errorTitle = "Couldn't save"
    var selectedStep: VisitStep? = .arrive
    /// The form or list open on top of the visit (shown by VisitScreen only).
    var sheet: VisitSheet?
    /// The room scan, when it is open.
    var scanning: ScanRequest?
    /// The drawing open for pins, when one is.
    var drawing: DrawingRequest?
    /// "Framing on the plan" is open (full screen, so dragging on the plan never drags a sheet away).
    var framingOpen = false
    /// UX-S4: GPS is being fetched, or the last try found nothing.
    private(set) var locating = false
    private(set) var gpsFailed = false
    /// The address nearest to the arrival position (display only), and the position it belongs to.
    private(set) var arrivalPlace: PlaceLookup.Result?
    private var arrivalPlaceFor: GPSFix?

    init(writer: VisitWriter, app: AppModel) {
        self.writer = writer
        self.app = app
        draft = writer.draft
    }

    var engineerID: String { draft.engineer.engineerID }
    var isSealed: Bool { draft.state == .sealed }

    /// Free space right now against the thresholds (logs store.space_low / _critical when it gets worse).
    var storageLevel: StorageLevel {
        deps.storage?.currentLevel(visitID: draft.visitID, projectNumber: draft.project.projectNumber) ?? .ok
    }

    /// Why a photo or scan can't start (almost no space), or nil.
    func storageBlock(_ kind: CaptureKind) -> String? { StorageAdvice.blocked(kind, at: storageLevel) }
    var deps: AppDependencies { app.deps }
    var saver: FormSaver { FormSaver(writer: writer, engineerID: engineerID, log: deps.log) }

    /// Read the draft again (after Agent B's capture views wrote to the writer directly).
    func refresh() {
        try? AutoProgress.apply(writer)
        draft = writer.draft
    }

    /// Show a problem in the visit's alert.
    func show(_ message: String, title: String = "Couldn't save") {
        errorTitle = title
        errorMessage = message
    }

    /// UX-S4: record GPS, date and time as soon as the visit opens (once); `force` is the retry button.
    func recordArrival(force: Bool = false) async {
        guard !locating, !isSealed, force || ArrivalGPS.shouldRecordAutomatically(draft) else { return }
        locating = true
        let fix = await deps.location.currentFix()
        locating = false
        // Written here, on the main actor, like every other change to the visit. No fix: nothing is written.
        if let fix, (try? Arrive.record(writer, fix: fix, now: Date())) != nil { gpsFailed = false } else { gpsFailed = true }
        refresh()
    }

    /// Look the arrival's address up once per position, when there is a connection.
    func lookUpArrivalPlace() async {
        guard let g = draft.arrivalGPS else { arrivalPlace = nil; arrivalPlaceFor = nil; return }
        if arrivalPlaceFor == g, case .found = arrivalPlace { return }
        guard isOnline else { arrivalPlace = nil; return }
        arrivalPlaceFor = g
        arrivalPlace = .looking
        let r = await PlaceLookup.find(g)
        // Recorded again meanwhile: that position has its own lookup.
        if arrivalPlaceFor == g { arrivalPlace = r }
    }

    var arrivalStatus: ArrivalGPS.Status { ArrivalGPS.status(draft, locating: locating, lastTryFailed: gpsFailed) }

    /// UX-S1: delete an element added by mistake. Returns the problem, or nil when deleted.
    func remove(_ id: String) -> String? {
        run { try Removal.remove(id, writer: writer) }.first
    }

    /// UX-S1: delete a photo or voice note taken by mistake.
    func removeMedia(_ id: String) -> String? {
        run { try Removal.removeMedia(id, writer: writer) }.first
    }

    var isOnline: Bool { app.network.isOnline }

    /// Apply one change; returns false and sets `errorMessage` when it fails.
    @discardableResult
    func apply(_ change: VisitChange) -> Bool {
        do {
            try writer.apply(change)
            refresh()
            return true
        } catch {
            errorMessage = Self.message(error)
            return false
        }
    }

    /// Save a form. Returns the problems to show next to their fields (empty = saved).
    func save<F: RecordForm>(_ form: F, itemIDs: [String] = []) -> [FormProblem] {
        runProblems { _ = try saver.save(form, itemIDs: itemIDs) }
    }

    func save<F: RecordForm & RemembersValues>(_ form: F, itemIDs: [String] = []) -> [FormProblem] {
        runProblems { _ = try saver.save(form, itemIDs: itemIDs, lastUsed: deps.lastUsed) }
    }

    func saveMeasurement(_ form: MeasurementForm) -> [FormProblem] {
        runProblems { _ = try saver.saveMeasurement(form, itemIDs: ["BLD-3"]) }
    }

    /// Run a change; the problems as plain messages (IDs turned into names).
    func run(_ body: () throws -> Void) -> [String] { runProblems(body).map(\.message) }

    /// Run a change; the problems with the field each is about.
    func runProblems(_ body: () throws -> Void) -> [FormProblem] {
        do {
            try body()
            refresh()
            return []
        } catch let e as FormErrors {
            return e.problems.map { FormProblem(field: $0.field, message: DisplayNames.clean($0.message, in: draft)) }
        } catch {
            return [FormProblem(field: "", message: Self.message(error))]
        }
    }

    var reviewOutcome: ReviewOutcome { deps.reviewGate.evaluate(draft).addingFloorPlanChecks(draft) }
    /// v2: the "3D scans and video" step only with the setting on; with it off, the v1 list.
    var steps: [StepProgress] {
        VisitSteps.progress(draft, review: reviewOutcome, v2Enabled: V2CaptureSetting.isEnabled)
    }
    var lastUsed: LastUsed { deps.lastUsed.load() }

    /// Photo / note IDs added since `before` (Agent B's capture views save straight to the writer).
    func newPhotoIDs(since before: Set<String>) -> [String] {
        refresh()
        return draft.photos.map(\.id).filter { !before.contains($0) }
    }

    func newNoteIDs(since before: Set<String>) -> [String] {
        refresh()
        return draft.notes.map(\.id).filter { !before.contains($0) }
    }

    var buildingID: String { draft.floorplan.buildings.first?.id ?? "" }

    /// UX-S11: walls by plain name ("Kitchen – north wall, 12' 4\""), never "W-3".
    func wallLabel(_ id: String) -> String { DisplayNames.wall(id, in: draft) }

    /// Any record, photo or note by plain name.
    func name(_ id: String) -> String { DisplayNames.element(id, in: draft) }

    static func message(_ error: Error) -> String {
        if let e = error as? VisitChangeError {
            switch e {
            case .visitSealed: return "This visit is finished and locked. Start a correction (Visits tab) to change it."
            case .badProjectNumber: return "Project numbers have 10 digits."
            case .removalNeedsSource: return "A wall to be removed needs the scope text or plan sheet that says so."
            case .endBeforeStart: return "The end time is before the start time. Check the iPad's date and time."
            case .pinOutsidePage: return "The pin is not on the page. Tap the drawing again."
            }
        }
        if let e = error as? VisitStartError { return e.message }
        if let e = error as? Correction.Failure { return e.message }
        if let e = error as? ReviewModel.Blocked { return e.message }
        if let e = error as? StoreError { return e.code.userMessage.isEmpty ? "Couldn't open this visit." : e.code.userMessage }
        if let e = error as? AssembleError { return e.code.userMessage.isEmpty ? "This visit can't be sent." : e.code.userMessage }
        if let e = error as? ServerError {
            let m = e.code.userMessage
            return m.isEmpty ? "Something went wrong." : m
        }
        return ErrorCode.storeWriteFailed.userMessage
    }
}
