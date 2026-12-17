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
    var selectedStep: VisitStep? = .arrive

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

    /// Save a form. Returns the problems to show next to the form (empty = saved).
    func save<F: RecordForm>(_ form: F, itemIDs: [String] = []) -> [String] {
        run { _ = try saver.save(form, itemIDs: itemIDs) }
    }

    func save<F: RecordForm & RemembersValues>(_ form: F, itemIDs: [String] = []) -> [String] {
        run { _ = try saver.save(form, itemIDs: itemIDs, lastUsed: deps.lastUsed) }
    }

    func saveMeasurement(_ form: MeasurementForm) -> [String] {
        run { _ = try saver.saveMeasurement(form, itemIDs: ["BLD-3"]) }
    }

    func run(_ body: () throws -> Void) -> [String] {
        do {
            try body()
            refresh()
            return []
        } catch let e as FormErrors {
            return e.messages
        } catch {
            return [Self.message(error)]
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

    func wallLabel(_ id: String) -> String {
        guard let w = draft.floorplan.walls.first(where: { $0.id == id }) else { return id }
        let rooms = draft.floorplan.rooms.filter { $0.values.wallIDs.contains(id) }.map(\.values.name)
        let where_ = rooms.isEmpty ? w.values.side.rawValue : rooms.joined(separator: " / ")
        return "\(id) \(where_), \(Units.feetInches(w.values.lengthFt))"
    }

    static func message(_ error: Error) -> String {
        if let e = error as? VisitChangeError {
            switch e {
            case .visitSealed: return "This visit is sealed and can't change. Start a correction instead."
            case .badProjectNumber: return "Project numbers have 10 digits."
            case .removalNeedsSource: return "A wall to be removed needs the scope text or plan sheet that says so."
            case .endBeforeStart: return "The end time is before the start time. Check the iPad's date and time."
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
