import Foundation

// App-side types for contracts/api/openapi.yaml. Lead-owned. JSON names match the contract.

public struct APIErrorBody: Codable, Equatable, Sendable {
    public init(error: Inner) { self.error = error }
    public struct Inner: Codable, Equatable, Sendable {
        public init(code: String, message: String, retry: String, requestID: String, details: [String]? = nil) {
            self.code = code; self.message = message; self.retry = retry; self.requestID = requestID
            self.details = details
        }
        public var code: String
        public var message: String
        public var retry: String
        public var requestID: String
        /// e.g. ["identical"] / ["different"] for MANIFEST_EXISTS; failing paths for PACKAGE_INVALID.
        public var details: [String]?
        enum CodingKeys: String, CodingKey { case code, message, retry, requestID = "request_id", details }
    }
    public var error: Inner
}

public struct SessionTokens: Codable, Equatable, Sendable {
    public init(accessToken: String, accessExpiresAt: String, refreshToken: String, refreshExpiresAt: String,
                engineer: EngineerRef, standinsActive: [String]? = nil) {
        self.accessToken = accessToken; self.accessExpiresAt = accessExpiresAt; self.refreshToken = refreshToken
        self.refreshExpiresAt = refreshExpiresAt; self.engineer = engineer; self.standinsActive = standinsActive
    }
    public var accessToken: String
    public var accessExpiresAt: String
    public var refreshToken: String
    public var refreshExpiresAt: String
    public var engineer: EngineerRef
    public var standinsActive: [String]?
    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token", accessExpiresAt = "access_expires_at", refreshToken = "refresh_token"
        case refreshExpiresAt = "refresh_expires_at", engineer, standinsActive = "standins_active"
    }
}

public struct ProjectSummary: Codable, Equatable, Sendable, Identifiable {
    public var projectNumber: String
    public var address: String
    public var jobType: JobType?
    public var jobTypeSource: String
    public var scopeSummary: String
    /// Our server's name for Hub's project type ("Deck/Patio/Porch"); nil or "" when not known.
    public var hubProjectType: String?
    /// "set_up", "not_set_up" (no checklist for this kind of project yet) or "unknown"; nil from older servers.
    public var siteCaptureSupport: String?
    /// "active" or "finished" (Hub's milestone: done, cancelled or on hold); nil from older servers (= active).
    public var stage: String?
    public var id: String { projectNumber }
    /// Finished projects are not downloaded by themselves (the engineer can still open and download one).
    public var isFinished: Bool { stage == "finished" }
    public init(projectNumber: String, address: String, jobType: JobType?, jobTypeSource: String, scopeSummary: String,
                hubProjectType: String? = nil, siteCaptureSupport: String? = nil, stage: String? = nil) {
        self.projectNumber = projectNumber; self.address = address; self.jobType = jobType
        self.jobTypeSource = jobTypeSource; self.scopeSummary = scopeSummary
        self.hubProjectType = hubProjectType; self.siteCaptureSupport = siteCaptureSupport; self.stage = stage
    }
    enum CodingKeys: String, CodingKey {
        case projectNumber = "project_number", address, jobType = "job_type", jobTypeSource = "job_type_source"
        case scopeSummary = "scope_summary", hubProjectType = "hub_project_type"
        case siteCaptureSupport = "site_capture_support", stage
    }
    /// D-JT-7: a job type this build does not know (a newer server) is read as "not known, the engineer picks",
    /// never as a broken project list.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        projectNumber = try c.decode(String.self, forKey: .projectNumber)
        address = try c.decode(String.self, forKey: .address)
        jobType = JobType.lenient(try c.decodeIfPresent(String.self, forKey: .jobType))
        jobTypeSource = try c.decode(String.self, forKey: .jobTypeSource)
        scopeSummary = try c.decode(String.self, forKey: .scopeSummary)
        hubProjectType = try c.decodeIfPresent(String.self, forKey: .hubProjectType)
        siteCaptureSupport = try c.decodeIfPresent(String.self, forKey: .siteCaptureSupport)
        stage = try c.decodeIfPresent(String.self, forKey: .stage)
    }
}

extension JobType {
    /// A job type from the server's text, or nil when it is missing or unknown to this build (D-JT-7).
    public static func lenient(_ raw: String?) -> JobType? { raw.flatMap(JobType.init(rawValue:)) }
}

public struct ProjectFile: Codable, Equatable, Sendable, Identifiable {
    public init(fileID: String, kind: String, bytes: Int64, contentType: String, label: String?, updatedAt: String? = nil) {
        self.fileID = fileID; self.kind = kind; self.bytes = bytes; self.contentType = contentType; self.label = label
        self.updatedAt = updatedAt
    }
    public var fileID: String
    public var kind: String
    public var bytes: Int64
    public var contentType: String
    public var label: String?
    /// When Design Hub last changed the file (nil from older servers). With `fileID` and `bytes`: is it newer?
    public var updatedAt: String?
    public var id: String { fileID }
    enum CodingKeys: String, CodingKey {
        case fileID = "file_id", kind, bytes, contentType = "content_type", label, updatedAt = "updated_at"
    }
}

public struct ProjectDetail: Codable, Equatable, Sendable {
    public init(projectNumber: String, address: String, jobType: JobType?, jobTypeSource: String, scopeSummary: String,
                files: [ProjectFile], hubProjectType: String? = nil, siteCaptureSupport: String? = nil) {
        self.projectNumber = projectNumber; self.address = address; self.jobType = jobType
        self.jobTypeSource = jobTypeSource; self.scopeSummary = scopeSummary; self.files = files
        self.hubProjectType = hubProjectType; self.siteCaptureSupport = siteCaptureSupport
    }
    public var projectNumber: String
    public var address: String
    public var jobType: JobType?
    public var jobTypeSource: String
    public var scopeSummary: String
    public var files: [ProjectFile]
    public var hubProjectType: String?
    public var siteCaptureSupport: String?
    enum CodingKeys: String, CodingKey {
        case projectNumber = "project_number", address, jobType = "job_type", jobTypeSource = "job_type_source"
        case scopeSummary = "scope_summary", files, hubProjectType = "hub_project_type"
        case siteCaptureSupport = "site_capture_support"
    }
    /// D-JT-7: an unknown job type is read as nil (the engineer picks), as in `ProjectSummary`.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        projectNumber = try c.decode(String.self, forKey: .projectNumber)
        address = try c.decode(String.self, forKey: .address)
        jobType = JobType.lenient(try c.decodeIfPresent(String.self, forKey: .jobType))
        jobTypeSource = try c.decode(String.self, forKey: .jobTypeSource)
        scopeSummary = try c.decode(String.self, forKey: .scopeSummary)
        files = try c.decode([ProjectFile].self, forKey: .files)
        hubProjectType = try c.decodeIfPresent(String.self, forKey: .hubProjectType)
        siteCaptureSupport = try c.decodeIfPresent(String.self, forKey: .siteCaptureSupport)
    }
}

/// GET /projects/{n}/checklist.
public struct ChecklistResponse: Codable, Equatable, Sendable {
    public init(projectNumber: String, jobType: JobType, standardListVersion: String, items: [Item],
                questions: JSONValue?, questionSetID: String?, questionsErrorCode: String? = nil, fable: Fable) {
        self.projectNumber = projectNumber; self.jobType = jobType; self.standardListVersion = standardListVersion
        self.items = items; self.questions = questions; self.questionSetID = questionSetID
        self.questionsErrorCode = questionsErrorCode; self.fable = fable
    }
    public struct Item: Codable, Equatable, Sendable {
        public init(id: String, source: ChecklistFile.Source, section: String, title: String, where: String? = nil,
                    how: ChecklistFile.How, values: [String]? = nil, why: String? = nil, required: Bool,
                    alsoAskedBy: [ChecklistFile.Source]? = nil, requiredIfPresent: Bool? = nil,
                    questionKey: String? = nil, help: String? = nil) {
            self.id = id; self.source = source; self.section = section; self.title = title; self.where = `where`
            self.how = how; self.values = values; self.why = why; self.required = required
            self.alsoAskedBy = alsoAskedBy; self.requiredIfPresent = requiredIfPresent; self.questionKey = questionKey
            self.help = help
        }
        public var id: String
        public var source: ChecklistFile.Source
        public var section: String
        public var title: String
        public var `where`: String?
        public var how: ChecklistFile.How
        public var values: [String]?
        public var why: String?
        public var required: Bool
        public var alsoAskedBy: [ChecklistFile.Source]?
        public var requiredIfPresent: Bool?
        public var questionKey: String?
        public var help: String?
        enum CodingKeys: String, CodingKey {
            case id, source, section, title, `where`, how, values, why, required, alsoAskedBy = "also_asked_by"
            case requiredIfPresent = "required_if_present", questionKey = "question_key", help
        }
    }
    public struct Fable: Codable, Equatable, Sendable {
        public init(status: ChecklistFile.FableStatus, schemaVersion: String?, errorCode: String? = nil) {
            self.status = status; self.schemaVersion = schemaVersion; self.errorCode = errorCode
        }
        public var status: ChecklistFile.FableStatus
        public var schemaVersion: String?
        public var errorCode: String?
        enum CodingKeys: String, CodingKey { case status, schemaVersion = "schema_version", errorCode = "error_code" }
    }
    public var projectNumber: String
    public var jobType: JobType
    public var standardListVersion: String
    public var items: [Item]
    /// The raw site question file, or nil. Read it with SiteQuestionsFormat.readQuestions.
    public var questions: JSONValue?
    public var questionSetID: String?
    /// Why questions are missing (CHECKLIST_QUESTIONS_UNAVAILABLE / _FORMAT), else nil.
    public var questionsErrorCode: String?
    public var fable: Fable
    enum CodingKeys: String, CodingKey {
        case projectNumber = "project_number", jobType = "job_type", standardListVersion = "standard_list_version"
        case items, questions, questionSetID = "question_set_id", questionsErrorCode = "questions_error_code", fable
    }
}

public struct FileToUpload: Codable, Equatable, Sendable {
    public var path: String
    public var bytes: Int64
    public var sha256: String
    public var md5Base64: String
    public var contentType: String
    public init(path: String, bytes: Int64, sha256: String, md5Base64: String, contentType: String) {
        self.path = path; self.bytes = bytes; self.sha256 = sha256; self.md5Base64 = md5Base64
        self.contentType = contentType
    }
    enum CodingKeys: String, CodingKey {
        case path, bytes, sha256, md5Base64 = "md5_base64", contentType = "content_type"
    }
}

public struct UploadURL: Codable, Equatable, Sendable {
    public init(path: String, url: String, method: String = "PUT", headers: [String: String], expiresAt: String) {
        self.path = path; self.url = url; self.method = method; self.headers = headers; self.expiresAt = expiresAt
    }
    public var path: String
    public var url: String
    public var method: String
    /// Send exactly these headers (Content-Type, Content-MD5, x-goog-if-generation-match: 0).
    public var headers: [String: String]
    public var expiresAt: String
    enum CodingKeys: String, CodingKey { case path, url, method, headers, expiresAt = "expires_at" }
}

public struct RemoteFileStatus: Codable, Equatable, Sendable {
    public init(path: String, state: State, errorCode: String? = nil, attempts: Int? = nil) {
        self.path = path; self.state = state; self.errorCode = errorCode; self.attempts = attempts
    }
    public enum State: String, Codable, Sendable { case pending, urlIssued = "url_issued", uploaded, verified, failed }
    public var path: String
    public var state: State
    public var errorCode: String?
    public var attempts: Int?
    enum CodingKeys: String, CodingKey { case path, state, errorCode = "error_code", attempts }
}

public struct RemoteVisitStatus: Codable, Equatable, Sendable {
    public init(visitID: String, projectNumber: String, state: State, filesTotal: Int, filesVerified: Int,
                manifestWrittenAt: String?, files: [RemoteFileStatus]) {
        self.visitID = visitID; self.projectNumber = projectNumber; self.state = state; self.filesTotal = filesTotal
        self.filesVerified = filesVerified; self.manifestWrittenAt = manifestWrittenAt; self.files = files
    }
    public enum State: String, Codable, Sendable { case registered, uploading, verifying, finalized, stuck }
    public var visitID: String
    public var projectNumber: String
    public var state: State
    public var filesTotal: Int
    public var filesVerified: Int
    public var manifestWrittenAt: String?
    public var files: [RemoteFileStatus]
    enum CodingKeys: String, CodingKey {
        case visitID = "visit_id", projectNumber = "project_number", state, filesTotal = "files_total"
        case filesVerified = "files_verified", manifestWrittenAt = "manifest_written_at", files
    }
}
