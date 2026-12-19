import CaptureModels
import Foundation

// C-06 Plan gen question forms. Built from `SiteQuestion.form`: values, a choice, or plain text for answer types the
// app doesn't know (logged as `checklist.question_unknown_type`, never dropped). Every question is required: it is
// closed by an answer, or by null with a reason. `assumed_now` (plan gen's current guess) stays hidden until the
// engineer has answered; then it is shown, and if the answer differs the app asks for a re-check. It is never copied
// into the answer.

/// Turns one answer into the changes that write it. Wired by the app to Agent E's `AnswerRecorder`, which writes the
/// answer and the matching element from ONE record (so the two always hold the same value).
public protocol AnswerRecording {
    func changes(for answer: SiteAnswer, question: SiteQuestion, draft: VisitDraft) throws -> [VisitChange]
}

/// Writes the answer only (no element update). Used when Agent E's recorder isn't wired in (previews, tests).
public struct AnswerOnlyRecorder: AnswerRecording {
    public init() {}
    public func changes(for answer: SiteAnswer, question: SiteQuestion, draft: VisitDraft) throws -> [VisitChange] {
        [.answerQuestion(answer)]
    }
}

/// One field of a question form.
public struct QuestionFieldInput: Equatable, Sendable, Identifiable {
    public let name: String
    public let kind: AnswerField.Kind
    /// Feet (`_ft`) or inches (`_in`) fields.
    public var number: Double?
    /// Text fields (and numbers typed into a text field, e.g. plies).
    public var text: String
    public var direction: Direction?
    public var cantCheck: Bool
    public var reason: String
    /// Method for this field only, when it differs from the answer's method.
    public var method: CaptureModels.Method?
    public var id: String { name }

    public init(field: AnswerField) {
        name = field.name; kind = field.kind; number = nil; text = ""; direction = nil; cantCheck = false; reason = ""
        method = nil
    }

    /// A readable label from the field name: "footing_width_in" → "Footing width (in)".
    public var label: String { QuestionText.label(name) }

    /// Fields written as numbers even when typed as text.
    static let integerFields: Set<String> = ["plies", "layers"]

    var jsonValue: JSONValue? {
        switch kind {
        case .feet: return number.map { .number(Units.storeFeet($0)) }
        case .inches: return number.map { .number(Units.storeInches($0)) }
        case .direction:
            switch direction {
            case .x?: return .string("x")
            case .y?: return .string("y")
            case .degrees(let d)?: return .number(d)
            case nil: return nil
            }
        case .text, .choice:
            guard let t = text.nonEmpty else { return nil }
            if Self.integerFields.contains(name), let i = Int(t) { return .number(Double(i)) }
            return .string(t)
        }
    }

    mutating func load(_ v: JSONValue) {
        switch (kind, v) {
        case (.feet, .number(let d)), (.inches, .number(let d)): number = d
        case (.direction, .string("x")): direction = .x
        case (.direction, .string("y")): direction = .y
        case (.direction, .number(let d)): direction = .degrees(d)
        case (_, .string(let s)): text = s
        case (_, .number(let d)): text = d.rounded() == d ? String(Int(d)) : String(d)
        case (_, .bool(let b)): text = b ? "true" : "false"
        default: break
        }
    }
}

public enum QuestionText {
    public static func label(_ name: String) -> String {
        var base = name, unit = ""
        if name.hasSuffix("_ft") { base = String(name.dropLast(3)); unit = " (ft)" }
        else if name.hasSuffix("_in") { base = String(name.dropLast(3)); unit = " (in)" }
        let words = base.replacingOccurrences(of: "_", with: " ")
        return words.prefix(1).uppercased() + String(words.dropFirst()) + unit
    }

    public static let noQuestions = "The office has no questions for this project. Nothing to answer here."
    public static let recheck = "Your answer differs from what the office assumed. Please check it again on site."
    public static let noChoiceFits = "None of these fits"
}

/// The form for one plan gen question.
public struct QuestionFormModel: Equatable, Sendable {
    public let question: SiteQuestion
    public let form: AnswerForm
    public var fields: [QuestionFieldInput]
    /// For choice questions.
    public var choice: String?
    /// For choice questions: none of the choices fits. Closes the question as null with a reason.
    public var noChoiceFits: Bool
    /// The whole answer can't be given (e.g. no access). Needs a reason.
    public var wholeNull: Bool
    public var wholeNullReason: String
    public var method: CaptureModels.Method?
    public var photos: [String]
    /// Why there is no photo, when the question requires one.
    public var photoNullReason: String
    /// Elements this answer is about (several allowed), e.g. ["J-1", "J-2"].
    public var elementIDs: [String]
    public var note: String
    /// The saved answer, once the engineer has answered.
    public private(set) var saved: SiteAnswer?
    /// The engineer looked again after the "differs from plan gen's assumption" prompt.
    public var recheckConfirmed: Bool

    public init(question: SiteQuestion, existing: SiteAnswer? = nil) {
        self.question = question
        form = question.form
        fields = form.kind == .choice ? [] : form.fields.map(QuestionFieldInput.init(field:))
        choice = nil; noChoiceFits = false; wholeNull = false; wholeNullReason = ""; method = .measured
        photos = []; photoNullReason = ""; elementIDs = []; note = ""; saved = nil; recheckConfirmed = false
        if let a = existing { load(a) }
    }

    mutating func load(_ a: SiteAnswer) {
        saved = a
        elementIDs = a.elementIDs; photos = a.photos; photoNullReason = a.photoNullReason ?? ""
        note = a.note ?? ""; method = a.method ?? .measured
        guard let ans = a.answer else {
            if form.kind == .choice && (a.nullReason ?? "").hasPrefix(QuestionText.noChoiceFits) {
                noChoiceFits = true
                wholeNullReason = String((a.nullReason ?? "").dropFirst(QuestionText.noChoiceFits.count + 2))
            } else {
                wholeNull = true; wholeNullReason = a.nullReason ?? ""
            }
            return
        }
        if form.kind == .choice { choice = ans["value"]?.stringValue; return }
        for i in fields.indices {
            let n = fields[i].name
            fields[i].method = a.methodByField[n]
            if let v = ans[n], !v.isNull { fields[i].load(v) } else if let r = a.nullReasons[n] {
                fields[i].cantCheck = true; fields[i].reason = r
            }
        }
    }

    /// Shown only after the engineer has answered. Never copied into the answer.
    public var assumedNowVisible: String? { saved == nil ? nil : question.assumedNow }

    /// After answering: the answer differs from plan gen's assumption and the engineer hasn't confirmed a re-check.
    public var needsRecheck: Bool {
        guard let a = saved, !recheckConfirmed else { return false }
        return a.differsFromAssumption(question) == true
    }

    public var photoRequired: Bool { question.photoRequired }

    /// Plan gen's answer type was unknown: the form is plain text.
    public var isUnknownType: Bool { form.unknownType != nil }

    /// Fill answer fields from an element that has the same field (e.g. a joist's width_in), so the answer and the
    /// element agree.
    public mutating func prefill(from element: JSONValue) {
        guard let o = element.objectValue else { return }
        for i in fields.indices {
            guard let v = o[fields[i].name], !v.isNull, fields[i].jsonValue == nil, !fields[i].cantCheck else { continue }
            fields[i].load(v)
        }
    }

    /// Build the answer: key and question text returned exactly, every field a value or null with a reason.
    public func build(answeredBy: String, answeredAt: String) throws -> SiteAnswer {
        var problems: [FormProblem] = []
        var answer: [String: JSONValue]?
        var nullReason: String?
        var nullReasons: [String: String] = [:]
        var byField: [String: CaptureModels.Method] = [:]
        var anyValue = false

        if wholeNull || noChoiceFits {
            if !ReasonText.isValid(wholeNullReason) {
                problems.append(FormProblem(field: "", message: "Say why this question can't be answered."))
            }
            let r = ReasonText.clean(wholeNullReason)
            nullReason = noChoiceFits ? "\(QuestionText.noChoiceFits): \(r)" : r
        } else if form.kind == .choice {
            if let c = choice, form.choices?.contains(c) == true {
                answer = ["value": .string(c)]
                anyValue = true
            } else {
                problems.append(FormProblem(field: "value", message: "Pick an answer, or \"\(QuestionText.noChoiceFits)\" and say why."))
            }
        } else {
            var a: [String: JSONValue] = [:]
            for f in fields {
                if f.cantCheck {
                    if ReasonText.isValid(f.reason) { nullReasons[f.name] = ReasonText.clean(f.reason) } else {
                        problems.append(FormProblem(field: f.name, message: "\(f.label): say why it can't be checked."))
                    }
                    a[f.name] = .null
                } else if let v = f.jsonValue {
                    if let d = v.numberValue, d < 0, f.kind != .direction {
                        problems.append(FormProblem(field: f.name, message: "\(f.label): can't be negative."))
                    }
                    a[f.name] = v
                    anyValue = true
                    if let m = f.method { byField[f.name] = m }
                } else {
                    problems.append(FormProblem(field: f.name,
                                                message: "\(f.label): enter a value, or tap \"Can't check\" and say why."))
                }
            }
            answer = a
        }

        if anyValue && method == nil { problems.append(FormProblem(field: "method", message: "Pick how you found this.")) }
        if question.photoRequired && photos.isEmpty && !ReasonText.isValid(photoNullReason) {
            problems.append(FormProblem(field: "photos", message: "Take a photo, or say why there is none."))
        }
        let m: CaptureModels.Method? = anyValue ? method : nil
        let a = SiteAnswer(key: question.key, question: question.question, elementIDs: elementIDs, answer: answer,
                           nullReason: nullReason, nullReasons: nullReasons, method: m,
                           methodByField: byField.filter { $0.value != m }, photos: photos,
                           photoNullReason: photos.isEmpty ? photoNullReason.nonEmpty : nil,
                           answeredBy: answeredBy, answeredAt: answeredAt, note: note.nonEmpty)
        guard problems.isEmpty else { throw FormErrors(problems) }
        let rule = a.problems(for: question)
        guard rule.isEmpty else { throw FormErrors(rule.map { FormProblem(field: "", message: $0) }) }
        return a
    }

    /// Mark as answered (shows `assumed_now` from now on).
    public mutating func markSaved(_ a: SiteAnswer) {
        saved = a
        recheckConfirmed = false
    }

    /// Fields where this answer and a picked element hold different values (the recorder writes both from one
    /// record; this shows the engineer before saving).
    public func mismatches(in draft: VisitDraft) -> [String] {
        guard let a = try? build(answeredBy: "ENG-0000", answeredAt: "2000-01-01T00:00:00Z"), let ans = a.answer else {
            return []
        }
        var out: [String] = []
        for id in elementIDs {
            guard let o = ElementLookup.json(id, in: draft)?.objectValue else { continue }
            for (k, v) in ans where !v.isNull {
                if let ev = o[k], !ev.isNull, ev != v { out.append("\(DisplayNames.element(id, in: draft)): \(QuestionText.label(k))") }
            }
        }
        return out.sorted()
    }
}

/// One element for the element picker.
public struct ElementOption: Equatable, Sendable, Identifiable {
    public var id: String
    public var label: String
    public var suggested: Bool
}

public enum ElementLookup {
    /// An element as its JSON object (for prefill and comparisons).
    public static func json(_ id: String, in d: VisitDraft) -> JSONValue? {
        func find<V>(_ list: [Record<V>]) -> JSONValue? {
            list.first { $0.id == id }.flatMap { try? PackageJSON.tree($0) }
        }
        let lookups: [() -> JSONValue?] = [
            { find(d.structure.members) }, { find(d.structure.foundations) }, { find(d.floorplan.walls) },
            { find(d.floorplan.wallTypes) }, { find(d.floorplan.openings) }, { find(d.floorplan.rooms) },
            { find(d.structure.roofing) }, { find(d.structure.sheathing) }, { find(d.structure.hardware) },
            { find(d.structure.chimneys) }, { find(d.floorplan.floors) }, { find(d.floorplan.buildings) },
            { find(d.site.groundSlopes) }, { find(d.site.propertyLines) }, { find(d.site.nearbyStructures) },
            { find(d.site.utilities) }, { find(d.measurements.measurements) }, { find(d.structure.postSupports) },
        ]
        for l in lookups { if let v = l() { return v } }
        return nil
    }

    /// Every element, those that share a field with the question first (e.g. joists for a joist question).
    public static func options(for q: SiteQuestion, in d: VisitDraft) -> [ElementOption] {
        var out: [ElementOption] = []
        let fields = Set(q.answerFields)
        func add<V>(_ list: [Record<V>], _ label: (Record<V>) -> String = { _ in "" }) {
            for r in list {
                // A round 3 optional value nobody recorded yet is left out of the tree; the record still has the field.
                let keys = ((try? PackageJSON.tree(r))?.objectValue.map { Set($0.keys) } ?? []).union(V.optionalValueFields)
                // UX-S11: by plain name, never the ID.
                out.append(ElementOption(id: r.id, label: DisplayNames.element(r.id, in: d),
                                         suggested: !fields.intersection(keys).subtracting(["value"]).isEmpty))
            }
        }
        add(d.structure.members) { "\($0.values.type.label), \($0.values.location)" }
        add(d.structure.foundations) { "Foundation, \($0.values.location)" }
        add(d.floorplan.walls) { "Wall, \($0.values.side.rawValue), \(Units.feetInches($0.values.lengthFt)) long" }
        add(d.floorplan.wallTypes) { _ in "Wall type" }
        add(d.floorplan.openings) { "\($0.values.kind.rawValue.capitalized) in \($0.values.wallID)" }
        add(d.floorplan.rooms) { $0.values.name }
        add(d.structure.roofing) { _ in "Roofing" }
        add(d.structure.sheathing) { _ in "Sheathing" }
        add(d.structure.hardware) { "\($0.values.kind.rawValue), \($0.values.location)" }
        add(d.structure.chimneys) { _ in "Chimney" }
        add(d.structure.postSupports) { "Under a new post, \($0.values.location)" }
        add(d.site.utilities) { $0.values.kind.label }
        return out.filter(\.suggested) + out.filter { !$0.suggested }
    }
}

/// Saves question answers.
public struct QuestionSaver {
    public let writer: VisitWriter
    public let recorder: AnswerRecording
    public let engineerID: String
    let now: () -> Date
    let log: FlowLog

    public init(writer: VisitWriter, recorder: AnswerRecording, engineerID: String, log: FlowLog = NoFlowLog(),
                now: @escaping () -> Date = Date.init) {
        self.writer = writer; self.recorder = recorder; self.engineerID = engineerID; self.log = log; self.now = now
    }

    /// Build, write (answer and element from one record, via the recorder) and close the question's checklist item.
    /// Returns the saved answer; the form then shows `assumed_now`.
    @discardableResult
    public func save(_ model: inout QuestionFormModel) throws -> SiteAnswer {
        let a = try model.build(answeredBy: engineerID, answeredAt: Timestamps.string(now()))
        let changes = try recorder.changes(for: a, question: model.question, draft: writer.draft)
        for c in changes { try writer.apply(c) }
        if !changes.contains(where: { if case .answerQuestion = $0 { return true } else { return false } }) {
            try writer.apply(.answerQuestion(a))
        }
        for item in writer.draft.checklist where item.questionKey == a.key {
            var p = writer.draft.progress[item.id] ?? ItemProgress()
            if a.answer != nil {
                p.status = .done; p.reason = nil
            } else {
                p.status = .closedWithReason; p.reason = a.nullReason
            }
            for c in a.elementIDs + a.photos where !p.captures.contains(c) { p.captures.append(c) }
            try writer.apply(.setItemProgress(itemID: item.id, progress: p))
        }
        log.log(.captureFormSaved, ["visit_id": writer.draft.visitID, "question_key": a.key])
        model.markSaved(a)
        return a
    }
}

/// The list of plan gen questions for the visit.
public struct QuestionListModel {
    public enum RowState: Equatable, Sendable {
        case open
        case answered
        case closedWithReason(String)
        /// Saved, but the saved answer no longer passes the rules (should not happen; shown so it gets fixed).
        case problem([String])
    }
    public struct Row: Equatable, Sendable, Identifiable {
        public var key: String
        public var question: String
        public var state: RowState
        public var unknownType: String?
        public var id: String { key }
    }

    public let rows: [Row]
    /// The file-level question set ID (returned with the answers), or nil when there are no questions.
    public let questionSetID: String?

    public init(draft: VisitDraft, log: FlowLog? = nil) {
        questionSetID = draft.questions?.questionSetID
        let qs = draft.questions?.siteVisitQuestions ?? []
        rows = qs.map { q in
            let state: RowState
            if let a = draft.answers.first(where: { $0.key == q.key }) {
                let p = a.problems(for: q)
                if !p.isEmpty { state = .problem(p) } else if a.answer == nil {
                    state = .closedWithReason(a.nullReason ?? "")
                } else { state = .answered }
            } else { state = .open }
            if let t = q.form.unknownType {
                log?.log(.checklistQuestionUnknownType, ["visit_id": draft.visitID, "question_key": q.key,
                                                         "answer_type": t,
                                                         "question_set_id": draft.questions?.questionSetID ?? ""])
            }
            return Row(key: q.key, question: q.question, state: state, unknownType: q.form.unknownType)
        }
    }

    public var isEmpty: Bool { rows.isEmpty }
    public var openCount: Int { rows.filter { if case .answered = $0.state { return false }
        if case .closedWithReason = $0.state { return false }; return true }.count }
    /// Every question answered or closed with a reason (true when there are none).
    public var allClosed: Bool { openCount == 0 }
}
