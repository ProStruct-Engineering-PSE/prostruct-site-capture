import Foundation
import CaptureModels

// Turns an engineer's answer to a plan gen question into visit changes, from ONE record, so site_answers.json and
// the main package JSON can never differ ("same value, two places", docs/PACKAGE_SCHEMA.md).
//
// Example: a "member" answer about J-1 gives
//   .answerQuestion(answer with width_in 1.5, depth_in 7.25, ...)
//   .upsertMember(J-1 with the same width_in, depth_in, spacing_in, span_ft, direction, species_grade)

public enum AnswerRecorder {
    public enum RecordError: Error, Equatable, Sendable {
        /// An element ID the answer names is not in the visit.
        case unknownElement(String)
        /// The answer value can't be stored in that element's field (e.g. text in a number field).
        case valueDoesNotFit(element: String, field: String)
        /// Values for fields the question doesn't ask for.
        case unexpectedFields([String])
        /// A null answer needs a reason.
        case nullAnswerNeedsReason
    }

    /// - Parameters:
    ///   - values: the engineer's values by answer field (missing fields are written as null). nil = the whole
    ///     answer is null; then `nullReason` is required.
    ///   - evidence: who, when, method, per-field methods, photos and null reasons (by field) for this answer.
    ///   - draft: the visit, to find the elements named in `elementIDs`.
    /// - Returns: `.answerQuestion` first, then one upsert per element whose fields overlap the answer.
    public static func record(_ question: SiteQuestion, values: [String: JSONValue]?, nullReason: String? = nil,
                              elementIDs: [String], evidence: Evidence, photoNullReason: String? = nil,
                              in draft: VisitDraft) throws -> [VisitChange] {
        let fields = question.answerFields
        guard let values else {
            guard ReviewGate.hasReason(nullReason) else { throw RecordError.nullAnswerNeedsReason }
            for id in elementIDs where !draft.allElementIDs.contains(id) { throw RecordError.unknownElement(id) }
            let a = SiteAnswer(key: question.key, question: question.question, elementIDs: elementIDs, answer: nil,
                               nullReason: nullReason, method: nil, photos: evidence.photos,
                               photoNullReason: photoNullReason, answeredBy: evidence.recordedBy,
                               answeredAt: evidence.recordedAt, note: evidence.note)
            return [.answerQuestion(a)]
        }
        let extra = values.keys.filter { !fields.contains($0) }.sorted()
        guard extra.isEmpty else { throw RecordError.unexpectedFields(extra) }

        var answer: [String: JSONValue] = [:]
        for f in fields { answer[f] = values[f] ?? .null }
        let nullFields = Set(answer.filter { $0.value.isNull }.map(\.key))
        let hasValue = nullFields.count < answer.count
        let method: CaptureModels.Method? = hasValue ? evidence.method : nil
        let a = SiteAnswer(key: question.key, question: question.question, elementIDs: elementIDs, answer: answer,
                           nullReasons: evidence.nullReasons.filter { nullFields.contains($0.key) }, method: method,
                           methodByField: evidence.methodByField.filter { !nullFields.contains($0.key) && $0.value != method },
                           photos: evidence.photos, photoNullReason: photoNullReason,
                           answeredBy: evidence.recordedBy, answeredAt: evidence.recordedAt, note: evidence.note)

        var changes: [VisitChange] = [.answerQuestion(a)]
        let writer = Writer(answer: a)
        for id in elementIDs {
            switch try writer.change(for: id, in: draft) {
            case .notFound: throw RecordError.unknownElement(id)
            case .noOverlap: continue
            case .change(let c): changes.append(c)
            }
        }
        return changes
    }

    /// Writes answer fields onto one record.
    struct Writer {
        let answer: SiteAnswer

        enum Lookup { case notFound, noOverlap, change(VisitChange) }

        func change(for id: String, in d: VisitDraft) throws -> Lookup {
            func look<V>(_ list: [Record<V>], _ wrap: (Record<V>) -> VisitChange) throws -> Lookup? {
                guard let r = list.first(where: { $0.id == id }) else { return nil }
                return try updated(r).map { .change(wrap($0)) } ?? .noOverlap
            }
            if let x = try look(d.floorplan.buildings, VisitChange.upsertBuilding) { return x }
            if let x = try look(d.floorplan.floors, VisitChange.upsertFloor) { return x }
            if let x = try look(d.floorplan.wallTypes, VisitChange.upsertWallType) { return x }
            if let x = try look(d.floorplan.walls, VisitChange.upsertWall) { return x }
            if let x = try look(d.floorplan.openings, VisitChange.upsertOpening) { return x }
            if let x = try look(d.floorplan.rooms, VisitChange.upsertRoom) { return x }
            if let x = try look(d.structure.members, VisitChange.upsertMember) { return x }
            if let x = try look(d.structure.foundations, VisitChange.upsertFoundation) { return x }
            if let x = try look(d.structure.sheathing, VisitChange.upsertSheathing) { return x }
            if let x = try look(d.structure.hardware, VisitChange.upsertHardware) { return x }
            if let x = try look(d.structure.chimneys, VisitChange.upsertChimney) { return x }
            if let x = try look(d.structure.roofing, VisitChange.upsertRoofing) { return x }
            if let x = try look(d.structure.postSupports, VisitChange.upsertPostSupport) { return x }
            if let x = try look(d.site.groundSlopes, VisitChange.upsertGroundSlope) { return x }
            if let x = try look(d.site.propertyLines, VisitChange.upsertPropertyLine) { return x }
            if let x = try look(d.site.nearbyStructures, VisitChange.upsertNearbyStructure) { return x }
            if let x = try look(d.site.utilities, VisitChange.upsertUtility) { return x }
            if let x = try look(d.measurements.measurements, VisitChange.upsertMeasurement) { return x }
            return .notFound
        }

        /// The record with the answer's values and their evidence written in, or nil if no field overlaps.
        func updated<V: RecordValues>(_ r: Record<V>) throws -> Record<V>? {
            guard let values = answer.answer, case .object(var o)? = try? PackageJSON.tree(r.values) else { return nil }
            // A round 3 optional value is left out of the tree while it has no value (never recorded, or "can't
            // check" with a reason). The record still has the field, so an answer for it is written like any other.
            for f in V.optionalValueFields where o[f] == nil { o[f] = .null }
            let overlap = values.keys.filter { o[$0] != nil }.sorted()
            guard !overlap.isEmpty else { return nil }
            for f in overlap { o[f] = values[f] }
            let newValues: V
            do { newValues = try decode(V.self, from: .object(o)) } catch {
                // Find the field that doesn't fit, for a clear message.
                let original = (try? PackageJSON.tree(r.values))?.objectValue ?? [:]
                for f in overlap {
                    var one = original
                    one[f] = values[f]
                    if (try? decode(V.self, from: .object(one))) == nil {
                        throw RecordError.valueDoesNotFit(element: r.id, field: f)
                    }
                }
                throw RecordError.valueDoesNotFit(element: r.id, field: overlap[0])
            }

            var ev = r.evidence
            let valueFields = Set(V.valueFields)
            if ev.method == nil, values.contains(where: { overlap.contains($0.key) && !$0.value.isNull }) {
                ev.method = answer.method
            }
            for f in overlap where valueFields.contains(f) {
                if values[f]?.isNull ?? true {
                    ev.nullReasons[f] = answer.nullReasons[f]
                    ev.methodByField[f] = nil
                } else {
                    ev.nullReasons[f] = nil
                    let m = answer.methodByField[f] ?? answer.method
                    ev.methodByField[f] = (m == ev.method) ? nil : m
                }
            }
            for p in answer.photos where !ev.photos.contains(p) { ev.photos.append(p) }
            ev.recordedBy = answer.answeredBy
            ev.recordedAt = answer.answeredAt
            ev.carriedFromVisit = nil
            return Record(id: r.id, values: newValues, evidence: ev)
        }

        private func decode<T: Decodable>(_ t: T.Type, from v: JSONValue) throws -> T {
            try JSONDecoder().decode(T.self, from: JSONEncoder().encode(v))
        }
    }
}
