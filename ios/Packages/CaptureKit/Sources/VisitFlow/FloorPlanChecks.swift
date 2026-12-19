import CaptureModels
import FloorPlan
import Foundation

// Agent B, first iPhone test fixes (A2-A4): the floor-plan checks the visit flow uses, kept in one place so the shared
// files (Steps.swift, Review.swift) only call in with one line each.
//
// - A3: RM-1 ("scan every room") is done only when rooms are scanned AND every gap in every room outline, every
//   possible furniture piece and every overlap between rooms is dealt with (FloorPlan's `RoomGaps.unresolved`).
// - A4: sealing is blocked while the plan's origin is provisional or its words and numbers disagree
//   (FloorPlan's `OriginCheck.problems`).

public enum FloorPlanChecks {
    /// What the engineer still has to deal with in the scanned rooms, in plain words (Rooms step "missing" list).
    public static func roomsMissing(_ d: VisitDraft) -> [String] {
        RoomGaps.unresolved(in: d).map(\.message)
    }

    /// The RM-1 change for AutoProgress: done once rooms are scanned and nothing is unresolved; back to not done
    /// (captures kept) when something new is unresolved. An item the engineer closed with a reason is left alone.
    static func rm1Changes(_ d: VisitDraft) -> [VisitChange] {
        let id = "RM-1"
        guard d.checklist.contains(where: { $0.id == id }), !d.scannedRooms.isEmpty else { return [] }
        let current = d.progress[id] ?? ItemProgress()
        let clean = RoomGaps.unresolved(in: d).isEmpty
        if clean && current.status == .notDone {
            return [.setItemProgress(itemID: id, progress: ItemProgress(status: .done, reason: nil,
                                                                        captures: d.scannedRooms))]
        }
        if !clean && current.status == .done {
            return [.setItemProgress(itemID: id, progress: ItemProgress(status: .notDone, reason: nil,
                                                                        captures: current.captures))]
        }
        return []
    }

    /// Blocking problems the review gate adds (origin words vs numbers).
    public static func sealBlockers(_ d: VisitDraft) -> [String] {
        BuildingSetup.missingOrigin(d) + OriginCheck.problems(in: d)
    }
}

extension ReviewOutcome {
    /// This outcome plus the floor-plan blockers (each once). Used wherever the gate decides about sealing.
    public func addingFloorPlanChecks(_ d: VisitDraft) -> ReviewOutcome {
        // Drawing pins that can't be packaged as they are (Part C) block the same way, and point at their step.
        let pins = DrawingPins.sealBlockers(d)
        let extra = (FloorPlanChecks.sealBlockers(d) + pins).filter { !blocking.contains($0) }
        guard !extra.isEmpty else { return addingFramingChecks(d) }
        var t = targets
        let originWords = Set(BuildingSetup.missingOrigin(d))
        for m in extra { t[m] = ReviewTarget(step: pins.contains(m) ? .drawings : originWords.contains(m) ? .building : .rooms) }
        return ReviewOutcome(canSeal: false, blocking: blocking + extra, warnings: warnings, targets: t)
            .addingFramingChecks(d)
    }
}
