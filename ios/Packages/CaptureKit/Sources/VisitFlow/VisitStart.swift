import CaptureModels
import Foundation

// Starting a visit (C-02 / C-04). Never needs the network: everything comes from the project cache, or, for a visit
// started from an address with no project, from the bundled standard list. A visit with no project can be captured
// and sealed, but upload is blocked until it is linked (VISIT_NOT_LINKED).

/// The standard checklist for a job type, merged with plan gen questions. Wired by the app to Agent E's
/// `StandardChecklists.list(for:)` + `ChecklistMerge.merge(standard:questions:fable:)`.
public protocol ChecklistProviding {
    func checklist(for jobType: JobType, questions: SiteQuestionSet?) throws -> (version: String, items: [ChecklistEntry])
}

/// Creates and opens visits on disk. Wired by the app to Agent A's `VisitStore` (`create(_:)`, `open(visitID:)`).
public protocol VisitRepository: AnyObject {
    func create(_ draft: VisitDraft) throws -> VisitWriter
    func open(visitID: String) throws -> VisitWriter
}

/// What the engineer chose on the start screen.
public enum VisitOrigin: Equatable, Sendable {
    /// A Hub project (downloaded or not).
    case project(projectNumber: String)
    /// Started on site from an address, linked to a project later.
    case address(String)
}

/// Why a visit can't start (shown as is).
public enum VisitStartError: Error, Equatable, Sendable {
    case notSignedIn
    case addressTooShort
    case badProjectNumber
    case checklistUnavailable(String)

    public var message: String {
        switch self {
        case .notSignedIn: return "Sign in first. After that, visits work with no signal."
        case .addressTooShort: return "Type the street address (number and street)."
        case .badProjectNumber: return "Project numbers have 10 digits."
        case .checklistUnavailable(let why): return "The checklist couldn't be loaded: \(why)"
        }
    }
}

/// Builds the first `VisitDraft` of a new visit.
public struct VisitStarter {
    public let cache: ProjectCache
    public let checklists: ChecklistProviding
    public let device: Manifest.Device
    /// Stand-ins active in this app build and server (written to the package's `standins_active`).
    public let standins: [String]
    let log: FlowLog

    public init(cache: ProjectCache, checklists: ChecklistProviding, device: Manifest.Device, standins: [String],
                log: FlowLog = NoFlowLog()) {
        self.cache = cache; self.checklists = checklists; self.device = device; self.standins = standins
        self.log = log
    }

    /// The job type to show first: the project's, when Hub has one. The engineer confirms or changes it.
    public func suggestedJobType(for projectNumber: String) -> JobType? {
        cache.entry(projectNumber)?.jobType ?? cache.entry(projectNumber)?.checklistJobType
    }

    /// The visit mode to show first on the start screen for a job type. A suggestion only.
    public func suggestedMode(for jobType: JobType) -> VisitMode { VisitMode.suggested(for: jobType) }

    public func makeDraft(origin: VisitOrigin, jobType: JobType, engineer: EngineerRef, visitID: String,
                          now: Date, projectAddress: String? = nil, mode: VisitMode = .full) throws -> VisitDraft {
        var projectNumber: String?
        var address: String
        var questions: SiteQuestionSet?
        var items: [ChecklistEntry]
        var version: String
        var fable = ChecklistFile.Fable(status: .failed, schemaVersion: nil)
        var standinsActive = Set(standins)

        switch origin {
        case .address(let a):
            guard let clean = a.nonEmpty, clean.count >= 5 else { throw VisitStartError.addressTooShort }
            address = clean
            (version, items) = try fromProvider(jobType, nil)
        case .project(let pn):
            guard Identifiers.isProjectNumber(pn) else { throw VisitStartError.badProjectNumber }
            projectNumber = pn
            let entry = cache.entry(pn)
            address = entry?.address ?? projectAddress ?? ""
            guard address.count >= 5 else { throw VisitStartError.addressTooShort }
            questions = cache.questions(pn)
            if let c = cache.checklist(pn), c.jobType == jobType {
                version = c.standardListVersion
                items = ChecklistConversion.entries(from: c, questions: questions)
                fable = ChecklistFile.Fable(status: c.fable.status, schemaVersion: c.fable.schemaVersion)
            } else {
                // Not downloaded, or the engineer changed the job type on site: the bundled standard list for the
                // chosen job type, plus the downloaded questions. Fable items are missing (banner shown).
                (version, items) = try fromProvider(jobType, questions)
                items = ChecklistConversion.addMissingQuestionItems(items, questions: questions)
            }
            if fable.status == .standin { standinsActive.insert(StandIn.fableChecklist.rawValue) }
        }

        var draft = VisitDraft(visitID: visitID,
                               project: ProjectRef(projectNumber: projectNumber, address: address, jobType: jobType),
                               engineer: engineer, startedAt: Timestamps.string(now), device: device,
                               standinsActive: standinsActive.sorted(), checklist: items,
                               standardListVersion: version, fable: fable, questions: questions)
        // UX-S5: the building exists from the start, so scanning and the site forms work at once. Its origin, axes
        // and north angle stay empty for the engineer: nothing is guessed, and the review asks for them.
        draft.floorplan.buildings = [BuildingSetup.starter(engineerID: engineer.engineerID, now: now)]
        // The mode the engineer picked: stored with the visit, and the checklist is scoped for it.
        draft.visitMode = mode
        draft.checklist = VisitModeRules.apply(mode, jobType: jobType, to: draft.checklist)
        var fields = ["visit_id": visitID, "job_type": jobType.rawValue, "visit_mode": mode.rawValue]
        if let pn = projectNumber { fields["project_number"] = pn }
        log.log(.visitStarted, fields)
        return draft
    }

    func fromProvider(_ jobType: JobType, _ q: SiteQuestionSet?) throws -> (String, [ChecklistEntry]) {
        do {
            let r = try checklists.checklist(for: jobType, questions: q)
            return (r.version, r.items)
        } catch {
            throw VisitStartError.checklistUnavailable("\(error)")
        }
    }

    /// Start a visit: build the draft and create it on disk.
    public func start(origin: VisitOrigin, jobType: JobType, signedIn: SignedInEngineer?, repository: VisitRepository,
                      now: Date = Date(), visitID: String? = nil, projectAddress: String? = nil,
                      mode: VisitMode = .full) throws -> VisitWriter {
        guard let who = signedIn else { throw VisitStartError.notSignedIn }
        let draft = try makeDraft(origin: origin, jobType: jobType, engineer: who.engineer,
                                  visitID: visitID ?? Identifiers.newVisitID(date: now), now: now,
                                  projectAddress: projectAddress, mode: mode)
        return try repository.create(draft)
    }
}

/// UX-S5: the building every visit starts with.
public enum BuildingSetup {
    public static let starterName = "Main house"
    public static let starterID = "B-1"

    /// "Main house" with the first floor. Origin, x, y and north are left empty: the engineer fills them in.
    public static func starter(engineerID: String, now: Date) -> Record<BuildingValues> {
        Record(id: starterID,
               values: BuildingValues(name: starterName, origin: "", xAxis: "", yAxis: "", northAngleDeg: nil,
                                      floorIDs: [.first], tapeCheckIDs: []),
               evidence: Evidence(method: nil, recordedBy: engineerID, recordedAt: Timestamps.string(now)))
    }

    /// The origin corner and both directions are written down.
    public static func hasOriginWords(_ b: Record<BuildingValues>) -> Bool {
        [b.values.origin, b.values.xAxis, b.values.yAxis].allSatisfy { $0.nonEmpty != nil }
    }

    /// "Main house: pick the origin corner and the x and y directions (Building setup)." for each building missing them.
    public static func missingOrigin(_ d: VisitDraft) -> [String] {
        d.floorplan.buildings.filter { !hasOriginWords($0) }.map {
            "\($0.values.name): pick the origin corner and the x and y directions (Building setup)."
        }
    }
}

/// Turns the downloaded checklist into checklist entries.
public enum ChecklistConversion {
    /// "R if present" items in the standard list (docs/CHECKLIST.md §1). The checklist response has no field for this
    /// yet (contract request), so it is known by ID.
    public static let requiredIfPresentIDs: Set<String> = ["RF-3", "ST-3", "REM-4"]

    public static func entries(from c: ChecklistResponse, questions: SiteQuestionSet?) -> [ChecklistEntry] {
        let qs = questions?.siteVisitQuestions ?? []
        let items = c.items.map { i -> ChecklistEntry in
            var key: String?
            if i.source == .planGen {
                key = qs.first { $0.key == i.id || i.id.hasSuffix(":" + $0.key) || i.id.hasSuffix("-" + $0.key)
                    || $0.question == i.title }?.key
            }
            return ChecklistEntry(id: i.id, source: i.source, section: i.section, title: i.title, where: i.where,
                                  how: i.how, values: i.values ?? [], why: i.why,
                                  // Plan gen questions are always required.
                                  required: i.source == .planGen ? true : i.required,
                                  requiredIfPresent: requiredIfPresentIDs.contains(i.id),
                                  alsoAskedBy: i.alsoAskedBy ?? [], questionKey: key)
        }
        return addMissingQuestionItems(items, questions: questions)
    }

    /// Every site-visit question gets an item. A question is never dropped, even if the list left it out.
    public static func addMissingQuestionItems(_ items: [ChecklistEntry], questions: SiteQuestionSet?) -> [ChecklistEntry] {
        var out = items
        let covered = Set(items.compactMap(\.questionKey))
        for q in questions?.siteVisitQuestions ?? [] where !covered.contains(q.key) {
            out.append(ChecklistEntry(id: q.key, source: .planGen, section: "Plan gen questions", title: q.question,
                                      how: .form, values: q.answerFields, required: true, questionKey: q.key))
        }
        return out
    }
}

/// A stand-in checklist provider using the demo's copy of the DRAFT standard list, for when Agent E's bundled lists
/// are not wired in (previews, demo).
public struct DemoChecklistProvider: ChecklistProviding {
    public init() {}
    public func checklist(for jobType: JobType, questions: SiteQuestionSet?) throws -> (version: String, items: [ChecklistEntry]) {
        (DemoServerAPI.standardListVersion,
         ChecklistConversion.addMissingQuestionItems(DemoServerAPI.standardEntries(for: jobType), questions: questions))
    }
}

/// Linking a visit started from an address to its Hub project (before upload).
public enum ProjectLink {
    /// Upload is blocked while this returns a code.
    public static func uploadBlocker(_ draft: VisitDraft) -> ErrorCode? {
        draft.project.projectNumber == nil ? .visitNotLinked : nil
    }

    public static func link(_ writer: VisitWriter, projectNumber: String, log: FlowLog = NoFlowLog()) throws {
        let pn = projectNumber.filter(\.isNumber)
        guard Identifiers.isProjectNumber(pn) else { throw VisitStartError.badProjectNumber }
        try writer.apply(.linkProject(projectNumber: pn))
        log.log(.visitLinked, ["visit_id": writer.draft.visitID, "project_number": pn])
    }
}
