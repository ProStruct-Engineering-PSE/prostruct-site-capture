import Foundation

// ALL reading and writing of plan gen's site questions and answers lives in this file (Utsav's draft format
// "0.2-draft", field names may still change). When his real export arrives, change it here only.

public enum SiteQuestionsFormat {
    public static let questionsFormat = "site-questions"
    public static let answersFormat = "site-answers"
    /// Versions this app can read. A different major/minor is refused, not guessed.
    public static let supportedVersions: Set<String> = ["0.2-draft"]
    public static let answerVersion = "0.2-draft"
    /// Only questions with this `who_can_answer` go to the engineer.
    public static let siteVisit = "site visit"

    public enum ReadError: Error, Equatable {
        case wrongFormat(String?)
        case unsupportedVersion(String?)
        case invalidJSON(String)
    }

    public static func readQuestions(_ data: Data) throws -> SiteQuestionSet {
        let raw: [String: JSONValue]
        do {
            guard let o = try JSONDecoder().decode(JSONValue.self, from: data).objectValue else {
                throw ReadError.invalidJSON("not an object")
            }
            raw = o
        } catch let e as ReadError { throw e } catch { throw ReadError.invalidJSON("\(error)") }
        guard raw["format"]?.stringValue == questionsFormat else { throw ReadError.wrongFormat(raw["format"]?.stringValue) }
        guard let v = raw["format_version"]?.stringValue, supportedVersions.contains(v) else {
            throw ReadError.unsupportedVersion(raw["format_version"]?.stringValue)
        }
        do { return try JSONDecoder().decode(SiteQuestionSet.self, from: data) } catch {
            throw ReadError.invalidJSON("\(error)")
        }
    }

    public static func writeAnswers(_ file: SiteAnswersFile) throws -> Data { try PackageJSON.encode(file) }

    public static func readAnswers(_ data: Data) throws -> SiteAnswersFile {
        try JSONDecoder().decode(SiteAnswersFile.self, from: data)
    }
}

public struct SiteQuestionSet: Codable, Equatable, Sendable {
    public var format: String
    public var formatVersion: String
    public var projectNumber: String
    public var questionSetID: String
    @Nullable public var createdAt: String?
    public var questions: [SiteQuestion]

    /// The questions the engineer answers on site. Every one is required; none is ever dropped.
    public var siteVisitQuestions: [SiteQuestion] {
        questions.filter { $0.whoCanAnswer == SiteQuestionsFormat.siteVisit }
    }

    enum CodingKeys: String, CodingKey {
        case format, formatVersion = "format_version", projectNumber = "project_number"
        case questionSetID = "question_set_id", createdAt = "created_at", questions
    }
}

public struct SiteQuestion: Codable, Equatable, Sendable {
    public var key: String
    /// Exact text. Returned unchanged with the answer.
    public var question: String
    @Nullable public var step: Int?
    @Nullable public var stepName: String?
    public var whoCanAnswer: String
    public var answerType: String
    public var answerFields: [String]
    @Nullable public var choices: [String]?
    /// Plan gen's current assumption. Hidden until the engineer has answered; never copied into the answer.
    @Nullable public var assumedNow: String?
    public var photoRequired: Bool

    enum CodingKeys: String, CodingKey {
        case key, question, step, stepName = "step_name", whoCanAnswer = "who_can_answer"
        case answerType = "answer_type", answerFields = "answer_fields", choices, assumedNow = "assumed_now"
        case photoRequired = "photo_required"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        key = try c.decode(String.self, forKey: .key)
        question = try c.decode(String.self, forKey: .question)
        _step = try c.decode(Nullable<Int>.self, forKey: .step)
        _stepName = try c.decode(Nullable<String>.self, forKey: .stepName)
        whoCanAnswer = try c.decode(String.self, forKey: .whoCanAnswer)
        answerType = try c.decodeIfPresent(String.self, forKey: .answerType) ?? "text"
        answerFields = try c.decodeIfPresent([String].self, forKey: .answerFields) ?? ["value"]
        _choices = try c.decode(Nullable<[String]>.self, forKey: .choices)
        _assumedNow = try c.decode(Nullable<String>.self, forKey: .assumedNow)
        photoRequired = try c.decodeIfPresent(Bool.self, forKey: .photoRequired) ?? false
    }

    /// How the app builds the answer form. Unknown types become plain text (and are logged), never dropped.
    public var form: AnswerForm {
        switch answerType {
        case "member", "dimensions":
            return AnswerForm(kind: .values, fields: answerFields.map(AnswerField.init(name:)), choices: nil)
        case "choice", "yes_no":
            let ch = choices ?? (answerType == "yes_no" ? ["Yes", "No"] : [])
            return AnswerForm(kind: .choice, fields: [AnswerField(name: "value", kind: .choice)], choices: ch)
        default:
            // Unknown type: one plain-text box per listed field (just "value" when none are listed).
            let names = answerFields.isEmpty ? ["value"] : answerFields
            return AnswerForm(kind: .plainText, fields: names.map { AnswerField(name: $0, kind: .text) }, choices: nil,
                              unknownType: answerType)
        }
    }
}

public struct AnswerForm: Equatable, Sendable {
    public enum Kind: Equatable, Sendable { case values, choice, plainText }
    public var kind: Kind
    public var fields: [AnswerField]
    public var choices: [String]?
    /// Set when the answer type was not known: show plain text and log `checklist.question_unknown_type`.
    public var unknownType: String?
    public init(kind: Kind, fields: [AnswerField], choices: [String]?, unknownType: String? = nil) {
        self.kind = kind; self.fields = fields; self.choices = choices; self.unknownType = unknownType
    }
    /// Field names the app doesn't know how to enter (shown as text and logged).
    public var unknownFields: [String] {
        kind == .plainText ? [] : fields.filter { $0.kind == .text && $0.name != "value" }.map(\.name)
    }
}

public struct AnswerField: Equatable, Sendable {
    public enum Kind: Equatable, Sendable { case feet, inches, direction, text, choice }
    public var name: String
    public var kind: Kind
    public init(name: String, kind: Kind) { self.name = name; self.kind = kind }
    /// Kind from the field name: `_ft` feet, `_in` inches, `direction`, anything else plain text.
    public init(name: String) {
        self.name = name
        if name.hasSuffix("_ft") { kind = .feet } else if name.hasSuffix("_in") { kind = .inches }
        else if name == "direction" { kind = .direction } else { kind = .text }
    }
}

public struct SiteAnswersFile: Codable, Equatable, Sendable {
    public var format: String = SiteQuestionsFormat.answersFormat
    public var formatVersion: String = SiteQuestionsFormat.answerVersion
    public var projectNumber: String
    /// nil when no question set was available for the visit (open question Q-04).
    @Nullable public var questionSetID: String?
    public var visitID: String
    public var answers: [SiteAnswer]
    public init(projectNumber: String, questionSetID: String?, visitID: String, answers: [SiteAnswer]) {
        self.projectNumber = projectNumber; self.questionSetID = questionSetID; self.visitID = visitID
        self.answers = answers
    }
    enum CodingKeys: String, CodingKey {
        case format, formatVersion = "format_version", projectNumber = "project_number"
        case questionSetID = "question_set_id", visitID = "visit_id", answers
    }
}

public struct SiteAnswer: Codable, Equatable, Sendable {
    public var key: String
    public var question: String
    /// Element IDs the answer covers, e.g. ["J-1", "J-2"]. Empty if none.
    public var elementIDs: [String]
    /// nil = the whole answer is null (then `nullReason` is required).
    public var answer: [String: JSONValue]?
    public var nullReason: String?
    public var nullReasons: [String: String]
    public var method: Method?
    public var methodByField: [String: Method]
    public var photos: [String]
    /// Why there is no photo when the question requires one. Our addition; agreed shape pending (Q-11).
    public var photoNullReason: String?
    public var answeredBy: String
    public var answeredAt: String
    public var note: String?
    public var carriedFromVisit: String?

    public init(key: String, question: String, elementIDs: [String], answer: [String: JSONValue]?,
                nullReason: String? = nil, nullReasons: [String: String] = [:], method: Method?,
                methodByField: [String: Method] = [:], photos: [String], photoNullReason: String? = nil,
                answeredBy: String, answeredAt: String, note: String? = nil, carriedFromVisit: String? = nil) {
        self.key = key; self.question = question; self.elementIDs = elementIDs; self.answer = answer
        self.nullReason = nullReason; self.nullReasons = nullReasons; self.method = method
        self.methodByField = methodByField; self.photos = photos; self.photoNullReason = photoNullReason
        self.answeredBy = answeredBy; self.answeredAt = answeredAt; self.note = note
        self.carriedFromVisit = carriedFromVisit
    }

    enum CodingKeys: String, CodingKey {
        case key, question, elementIDs = "element_ids", answer, nullReason = "null_reason"
        case nullReasons = "null_reasons", method, methodByField = "method_by_field", photos
        case photoNullReason = "photo_null_reason", answeredBy = "answered_by", answeredAt = "answered_at", note
        case carriedFromVisit = "carried_from_visit"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        key = try c.decode(String.self, forKey: .key)
        question = try c.decode(String.self, forKey: .question)
        elementIDs = try c.decodeIfPresent([String].self, forKey: .elementIDs) ?? []
        answer = try c.decodeIfPresent([String: JSONValue].self, forKey: .answer)
        nullReason = try c.decodeIfPresent(String.self, forKey: .nullReason)
        nullReasons = try c.decodeIfPresent([String: String].self, forKey: .nullReasons) ?? [:]
        method = try c.decodeIfPresent(Method.self, forKey: .method)
        methodByField = try c.decodeIfPresent([String: Method].self, forKey: .methodByField) ?? [:]
        photos = try c.decodeIfPresent([String].self, forKey: .photos) ?? []
        photoNullReason = try c.decodeIfPresent(String.self, forKey: .photoNullReason)
        answeredBy = try c.decode(String.self, forKey: .answeredBy)
        answeredAt = try c.decode(String.self, forKey: .answeredAt)
        note = try c.decodeIfPresent(String.self, forKey: .note)
        carriedFromVisit = try c.decodeIfPresent(String.self, forKey: .carriedFromVisit)
    }

    /// Written like Utsav's sample: `null_reason` only when the answer is null, `null_reasons` otherwise.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(key, forKey: .key)
        try c.encode(question, forKey: .question)
        try c.encode(elementIDs, forKey: .elementIDs)
        if let a = answer {
            try c.encode(a, forKey: .answer)
            try c.encode(nullReasons, forKey: .nullReasons)
        } else {
            try c.encodeNil(forKey: .answer)
            try c.encode(nullReason ?? "", forKey: .nullReason)
        }
        if let m = method { try c.encode(m, forKey: .method) } else { try c.encodeNil(forKey: .method) }
        try c.encode(methodByField, forKey: .methodByField)
        try c.encode(photos, forKey: .photos)
        if let p = photoNullReason { try c.encode(p, forKey: .photoNullReason) }
        try c.encode(answeredBy, forKey: .answeredBy)
        try c.encode(answeredAt, forKey: .answeredAt)
        if let n = note { try c.encode(n, forKey: .note) } else { try c.encodeNil(forKey: .note) }
        if let v = carriedFromVisit { try c.encode(v, forKey: .carriedFromVisit) }
    }

    /// Problems that stop this answer from closing its question (empty = closed).
    public func problems(for q: SiteQuestion) -> [String] {
        var out: [String] = []
        if key != q.key { out.append("key differs from the question") }
        if question != q.question { out.append("question text must be returned exactly") }
        if let a = answer {
            for f in q.answerFields where a[f] == nil { out.append("'\(f)' missing: give a value or null with a reason") }
            for (f, v) in a where v.isNull && !NullReason.isValid(nullReasons[f]) { out.append("'\(f)' is null without a reason") }
            if a.values.contains(where: { !$0.isNull }) && method == nil { out.append("method missing") }
            if let ch = q.form.choices, q.form.kind == .choice, let v = a["value"], !v.isNull,
               !(v.stringValue.map(ch.contains) ?? false) {
                out.append("value is not one of the choices: use null with a reason")
            }
            // assumed_now is never pre-filled (the form hides it until the engineer has answered). An engineer who
            // independently finds the same thing may say so, so equal values are not refused here.
        } else if !NullReason.isValid(nullReason) {
            out.append("a null answer needs a reason")
        }
        if q.photoRequired && photos.isEmpty && !NullReason.isValid(photoNullReason) {
            out.append("a photo is required, or say why there is none")
        }
        return out
    }

    /// After answering: does the answer differ from plan gen's assumption? Then the app asks for a re-check.
    /// Choice answers: differs unless the assumption starts with the chosen value. Number answers: differs when a number
    /// in the assumption is not among the answer's numbers, counting actual lumber sizes as their nominal size
    /// (1.5 x 7.25 counts as 2 and 8). Extra answer numbers (e.g. a span) don't count. nil when it can't tell.
    public func differsFromAssumption(_ q: SiteQuestion) -> Bool? {
        guard let assumed = q.assumedNow?.lowercased(), let a = answer else { return nil }
        if let v = a["value"]?.stringValue {
            // The whole chosen value must start the assumption ("No" matches "No, asphalt shingles";
            // "Perpendicular to the wall, resting on it" does not match "..., passing over it").
            return !assumed.hasPrefix(v.lowercased().trimmingCharacters(in: .whitespaces))
        }
        let assumedNumbers = assumed.split(whereSeparator: { !"0123456789.".contains($0) }).compactMap { Double($0) }
        guard !assumedNumbers.isEmpty else { return nil }
        var answered = Set(a.values.compactMap(\.numberValue))
        for (nominal, actual) in Self.lumberActualByNominal where answered.contains(actual) { answered.insert(nominal) }
        return !assumedNumbers.allSatisfy(answered.contains)
    }

    /// Nominal lumber size to actual dressed size, inches.
    public static let lumberActualByNominal: [(nominal: Double, actual: Double)] =
        [(1, 0.75), (2, 1.5), (3, 2.5), (4, 3.5), (6, 5.5), (8, 7.25), (10, 9.25), (12, 11.25), (14, 13.25)]
}
