import CaptureModels
import Foundation

/// A local stand-in for our server, so the whole flow runs on a phone with no server (Debug builds only).
/// Everything it returns is made up and labelled "(made up)". The app shows "STAND-IN" whenever it is selected.
///
/// - Sign-in: any email works; any 6-digit code works except `000000`, which is refused (to see the error).
/// - Projects: three made-up projects. Project 0000000001 carries Utsav's sample site questions.
/// - Files: small made-up PDF drawings written to `fileDirectory`, returned as file URLs.
/// - Checklist: the DRAFT standard list for the job type, the sample questions (project 0000000001 only), and
///   Fable status "standin" (no extra items).
public struct DemoServerAPI: ServerAPI {
    public static let engineer = EngineerRef(engineerID: "ENG-DEMO", name: "Demo Engineer (made up)")
    public static let refusedCode = "000000"
    public static let questionsProject = "0000000001"
    /// Stand-ins this server stands in for (shown in Settings and written to the visit's `standins_active`).
    public static let standins: [String] = [StandIn.hubAuth.rawValue, StandIn.hubProjects.rawValue,
                                             StandIn.questionSource.rawValue, StandIn.fableChecklist.rawValue]
    public static let standardListVersion = "demo-draft-0"

    public let fileDirectory: URL
    let now: @Sendable () -> Date

    public init(fileDirectory: URL, now: @escaping @Sendable () -> Date = { Date() }) {
        self.fileDirectory = fileDirectory; self.now = now
    }

    public static let projectList: [ProjectSummary] = [
        ProjectSummary(projectNumber: "0000000001", address: "100 Example Street, Sampletown, CA (made up)",
                       jobType: .remodel, jobTypeSource: "hub_service_type",
                       scopeSummary: "Remove the wall between kitchen and living room, new beam (made up)"),
        ProjectSummary(projectNumber: "0000000002", address: "22 Sample Avenue, Demoville, CA (made up)",
                       jobType: .adu, jobTypeSource: "hub_service_type",
                       scopeSummary: "Detached ADU in the back yard (made up)"),
        ProjectSummary(projectNumber: "0000000003", address: "7 Placeholder Lane, Testburg, CA (made up)",
                       jobType: nil, jobTypeSource: "unknown",
                       scopeSummary: "Garage to living space, job type not set in Hub (made up)"),
        // A kind of project Site Capture has no checklist for yet: the app says so and still lets the visit start.
        ProjectSummary(projectNumber: "0000000004", address: "15 Sample Court, Demoville, CA (made up)",
                       jobType: nil, jobTypeSource: "unknown",
                       scopeSummary: "New deck at the back of the house (made up)",
                       hubProjectType: "Deck/Patio/Porch", siteCaptureSupport: "not_set_up"),
    ]

    public func sendCode(email: String) async throws {
        guard SignInModel.cleanEmail(email) != nil else { throw ServerError(code: .badRequest) }
    }

    public func verifyCode(email: String, code: String, deviceID: String) async throws -> SessionTokens {
        guard code != Self.refusedCode else { throw ServerError(code: .authCodeInvalid) }
        return tokens()
    }

    public func refresh(refreshToken: String) async throws -> SessionTokens {
        guard refreshToken.hasPrefix("demo-refresh-") else { throw ServerError(code: .authSessionExpired) }
        return tokens()
    }

    func tokens() -> SessionTokens {
        let n = now()
        let json: [String: JSONValue] = [
            "access_token": .string("demo-access-\(Int(n.timeIntervalSince1970))"),
            "access_expires_at": .string(Timestamps.string(n.addingTimeInterval(3600))),
            "refresh_token": .string("demo-refresh-\(Int(n.timeIntervalSince1970))"),
            "refresh_expires_at": .string(Timestamps.string(n.addingTimeInterval(30 * 86400))),
            "engineer": .object(["engineer_id": .string(Self.engineer.engineerID), "name": .string(Self.engineer.name)]),
            "standins_active": .array(Self.standins.map(JSONValue.string)),
        ]
        // SessionTokens has no public memberwise init; it is built the way the app gets it: from JSON.
        return try! JSONDecoder().decode(SessionTokens.self, from: JSONEncoder().encode(JSONValue.object(json)))
    }

    public func projects() async throws -> [ProjectSummary] { Self.projectList }

    public func project(_ projectNumber: String) async throws -> ProjectDetail {
        guard let p = Self.projectList.first(where: { $0.projectNumber == projectNumber }) else {
            throw ServerError(code: .hubProjectNotFound)
        }
        let files: [JSONValue] = [
            .object(["file_id": .string("F1"), "kind": .string("existing_drawing"), "bytes": .number(2000),
                     "content_type": .string("application/pdf"),
                     "label": .string("Existing floor plan (made up).pdf")]),
            .object(["file_id": .string("F2"), "kind": .string("permit"), "bytes": .number(2000),
                     "content_type": .string("application/pdf"), "label": .string("Old permit (made up).pdf")]),
        ]
        let json: JSONValue = .object([
            "project_number": .string(p.projectNumber), "address": .string(p.address),
            "job_type": p.jobType.map { .string($0.rawValue) } ?? .null, "job_type_source": .string(p.jobTypeSource),
            "scope_summary": .string(p.scopeSummary), "files": .array(files),
            "hub_project_type": .string(p.hubProjectType ?? ""),
            "site_capture_support": .string(p.siteCaptureSupport ?? "unknown"),
        ])
        return try JSONDecoder().decode(ProjectDetail.self, from: JSONEncoder().encode(json))
    }

    public func fileDownloadURL(projectNumber: String, fileID: String) async throws -> URL {
        guard Self.projectList.contains(where: { $0.projectNumber == projectNumber }), ["F1", "F2"].contains(fileID)
        else { throw ServerError(code: .hubFileUnavailable) }
        try FileManager.default.createDirectory(at: fileDirectory, withIntermediateDirectories: true)
        let url = fileDirectory.appendingPathComponent("demo-\(projectNumber)-\(fileID).pdf")
        let title = fileID == "F1" ? "Existing floor plan" : "Old permit"
        let pdf = DemoPDF.make(lines: ["\(title) (MADE UP)", "Project \(projectNumber)",
                                       "Demo drawing from the STAND-IN server.", "Not a real project."])
        try pdf.write(to: url, options: .atomic)
        return url
    }

    public func checklist(projectNumber: String, jobType: JobType) async throws -> ChecklistResponse {
        guard Self.projectList.contains(where: { $0.projectNumber == projectNumber }) else {
            throw ServerError(code: .hubProjectNotFound)
        }
        var items: [JSONValue] = Self.standardEntries(for: jobType).map { e in
            .object(["id": .string(e.id), "source": .string("standard"), "section": .string(e.section),
                     "title": .string(e.title), "how": .string(e.how.rawValue), "required": .bool(e.required),
                     "why": .null, "where": .null, "values": .array([])])
        }
        var questions: JSONValue = .null
        var setID: JSONValue = .null
        if projectNumber == Self.questionsProject {
            let raw = try JSONDecoder().decode(JSONValue.self, from: Data(DemoData.sampleQuestionsJSON.utf8))
            let set = try SiteQuestionsFormat.readQuestions(Data(DemoData.sampleQuestionsJSON.utf8))
            questions = raw
            setID = .string(set.questionSetID)
            for q in set.siteVisitQuestions {
                items.append(.object(["id": .string(q.key), "source": .string("plan_gen"),
                                      "section": .string("Plan gen questions"), "title": .string(q.question),
                                      "how": .string("form"), "required": .bool(true), "why": .null,
                                      "values": .array(q.answerFields.map(JSONValue.string))]))
            }
        }
        let json: JSONValue = .object([
            "project_number": .string(projectNumber), "job_type": .string(jobType.rawValue),
            "standard_list_version": .string(Self.standardListVersion), "items": .array(items),
            "questions": questions, "question_set_id": setID,
            "fable": .object(["status": .string("standin"), "schema_version": .null,
                              "error_code": .string(ErrorCode.fableStandin.rawValue)]),
        ])
        return try JSONDecoder().decode(ChecklistResponse.self, from: JSONEncoder().encode(json))
    }

    /// The DRAFT standard list (docs/CHECKLIST.md §1) plus a few job-type extras (§2). A stand-in for Agent E's
    /// bundled lists: the demo server only.
    public static func standardEntries(for jobType: JobType) -> [ChecklistEntry] {
        var list = DemoData.standardRows.map { r in
            ChecklistEntry(id: r.0, source: .standard, section: r.1, title: r.2, how: r.3, required: r.4,
                           requiredIfPresent: r.5)
        }
        switch jobType {
        case .adu:
            // Filed under "ADU" with the bundled list's titles, as the real checklist does (round 3 review).
            list.append(ChecklistEntry(id: "ADU-1", source: .standard, section: "ADU",
                                       title: "Detached ADU: distance from the main house to the ADU pad",
                                       how: .measurement, required: true))
            list.append(ChecklistEntry(id: "ADU-2", source: .standard, section: "ADU",
                                       title: "Distance to every property line near the ADU pad", how: .measurement,
                                       required: true))
        case .addition:
            list.append(ChecklistEntry(id: "ADD-1", source: .standard, section: "Framing",
                                       title: "Tie-in wall: framing, sheathing and foundation where the new part joins",
                                       how: .form, required: true))
        case .garageConversion:
            list.append(ChecklistEntry(id: "GAR-1", source: .standard, section: "Foundation",
                                       title: "Garage slab thickness at an edge (if visible) and cracks", how: .form,
                                       required: true))
            list.append(ChecklistEntry(id: "GAR-2", source: .standard, section: "Framing",
                                       title: "Garage door header: size and span", how: .form, required: true))
            // Round 3 job-type items, worded as in the bundled standard list (Checklist/Resources/standard-v0.1.json),
            // so a downloaded demo project shows their cards and form rows too.
            list.append(ChecklistEntry(id: "GC-6", source: .standard, section: "Garage conversion",
                                       title: "Garage slab: moisture barrier visible?", how: .form, required: true))
            list.append(ChecklistEntry(id: "GC-7", source: .standard, section: "Garage conversion",
                                       title: "Attic clear height above the ceiling joists", how: .form,
                                       required: true))
        case .remodel:
            list.append(ChecklistEntry(id: "RMV-1", source: .standard, section: "Walls",
                                       title: "Walls to be removed (scope or plan sheet named), framing above each",
                                       how: .form, required: true))
            // Round 3 (see the garage conversion note above).
            list.append(ChecklistEntry(id: "REM-4", source: .standard, section: "Remodel",
                                       title: "Removed bearing wall: what is under each new post location today",
                                       how: .form, required: true, requiredIfPresent: true))
        case .additionRemodel, .lbwr, .deckPatioPorch, .retainingWall, .legalization:
            // The demo server keeps its short lists; the real lists come from the bundled standard file (D-JT-2).
            break
        }
        return list
    }
}

/// A tiny one-page PDF with a few lines of text (for the demo drawings). Plain PDF 1.4, Helvetica.
public enum DemoPDF {
    public static func make(lines: [String]) -> Data {
        func esc(_ s: String) -> String {
            s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "(", with: "\\(")
                .replacingOccurrences(of: ")", with: "\\)")
        }
        var stream = "BT /F1 18 Tf 50 740 Td 24 TL\n"
        for l in lines { stream += "(\(esc(l))) Tj T*\n" }
        stream += "ET\n0 0 1 RG 50 100 m 560 100 l 560 600 l 50 600 l h S\n"
        let objects = [
            "<< /Type /Catalog /Pages 2 0 R >>",
            "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 4 0 R /Resources << /Font << /F1 5 0 R >> >> >>",
            "<< /Length \(stream.utf8.count) >>\nstream\n\(stream)endstream",
            "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
        ]
        var out = "%PDF-1.4\n"
        var offsets: [Int] = []
        for (i, o) in objects.enumerated() {
            offsets.append(out.utf8.count)
            out += "\(i + 1) 0 obj\n\(o)\nendobj\n"
        }
        let xref = out.utf8.count
        out += "xref\n0 \(objects.count + 1)\n0000000000 65535 f \n"
        for o in offsets { out += String(format: "%010d 00000 n \n", o) }
        out += "trailer\n<< /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(xref)\n%%EOF\n"
        return Data(out.utf8)
    }
}
