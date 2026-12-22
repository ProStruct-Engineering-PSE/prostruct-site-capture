import CaptureModels
import FloorPlan
import Foundation

/// What happened when a form was saved.
public enum SaveOutcome: Equatable, Sendable {
    case saved(id: String)
    /// Nothing changed, so nothing was written. In a correction, a carried value keeps its original who/when.
    case unchanged(id: String)
    public var id: String {
        switch self { case .saved(let i), .unchanged(let i): return i }
    }
}

/// Saves forms through the visit writer (journaled to disk by CaptureCore before the screen says "Saved").
public struct FormSaver {
    public let writer: VisitWriter
    public let engineerID: String
    let now: () -> Date
    let log: FlowLog

    public init(writer: VisitWriter, engineerID: String, log: FlowLog = NoFlowLog(), now: @escaping () -> Date = Date.init) {
        self.writer = writer; self.engineerID = engineerID; self.log = log; self.now = now
    }

    public var stamp: Stamp { Stamp(by: engineerID, date: now()) }

    /// Build, check and save the form. `itemIDs` are checklist items this record answers: they are marked done and
    /// the record's ID is added to their captures.
    @discardableResult
    public func save<F: RecordForm>(_ form: F, itemIDs: [String] = []) throws -> SaveOutcome {
        let id = form.original?.id ?? form.newID(in: writer.draft)
        let built = try form.build(id: id, stamp: stamp)
        // D-PG-9: facts kept apart from the record (plangen_fields.json). Written only when they change.
        let facts = (form as? HasPlangenFacts)?.plangenChanges(id: id) ?? []
        var probe = writer.draft
        for c in facts { try c.apply(to: &probe) }
        let factsChanged = probe.plangen != writer.draft.plangen
        let recordSame = form.original.map { Self.sameContent($0, built) } ?? false
        if recordSame && !factsChanged {
            // Nothing to write, but the engineer confirmed this record for these items (e.g. a scanned door): link it.
            if !itemIDs.isEmpty { try markDone(itemIDs, capture: id) }
            return .unchanged(id: id)
        }
        if recordSame {
            // Only the facts changed: the record (and a carried value's who/when) stays as it is.
            for c in facts { try writer.apply(c) }
            if !itemIDs.isEmpty { try markDone(itemIDs, capture: id) }
            return .saved(id: id)
        }
        try writer.apply(F.change(built))
        if factsChanged { for c in facts { try writer.apply(c) } }
        // A wall type is measured once and applies to every wall of that type: carry a new thickness to its walls.
        if let wallType = built as? Record<WallTypeValues> {
            for change in WallTypes.changesAfterTypeUpdate(wallType, in: writer.draft) { try writer.apply(change) }
        }
        // A wall marked bearing is on the framing plan; one that no longer is, is taken off it (FramingPlacement.swift).
        if let wall = built as? Record<WallValues> { try FramingPlacement.syncBearingRun(wall, saver: self) }
        try markDone(itemIDs, capture: id)
        try AutoProgress.apply(writer)
        log.log(.captureFormSaved, ["visit_id": writer.draft.visitID, "element_id": id])
        return .saved(id: id)
    }

    /// Link a capture (photo, note, scan or element ID) to checklist items, and mark each done only when the
    /// capture really shows it done (`ItemEvidence`): a record with a value in a field the item asks for, or a photo
    /// for a photo item. Rule items (e.g. BLD-3) are left to `AutoProgress`, which runs at the end. An item the
    /// engineer closed with a reason keeps its reason.
    public func markDone(_ itemIDs: [String], capture: String) throws {
        for item in itemIDs {
            var p = writer.draft.progress[item] ?? ItemProgress()
            if !p.captures.contains(capture) { p.captures.append(capture) }
            let entry = writer.draft.checklist.first { $0.id == item }
            let counts: Bool
            if ItemEvidence.isRuled(item) {
                counts = false
            } else if let e = entry, ItemEvidence.isValueItem(e) {
                counts = ItemEvidence.captureSupports(capture, item: e, in: writer.draft)
            } else {
                counts = true
            }
            if counts { p.status = .done; p.reason = nil; p.closedByPins = nil }
            try writer.apply(.setItemProgress(itemID: item, progress: p))
        }
        try AutoProgress.apply(writer)
    }

    /// Same values and evidence, ignoring who/when. Edited values become new (new who/when, not carried);
    /// unchanged ones are not written again, so carried values keep their original who/when.
    public static func sameContent<V>(_ a: Record<V>, _ b: Record<V>) -> Bool {
        guard a.values == b.values else { return false }
        var ea = a.evidence, eb = b.evidence
        ea.recordedBy = ""; ea.recordedAt = ""; ea.carriedFromVisit = nil
        eb.recordedBy = ""; eb.recordedAt = ""; eb.carriedFromVisit = nil
        return ea == eb
    }
}

// MARK: remembering last-used values

/// The values an engineer used last, per form and field, to fill in the next form faster
/// (e.g. the last joist was "2x8 at 16 in").
public struct LastUsed: Codable, Equatable, Sendable {
    public var forms: [String: [String: String]] = [:]
    public init() {}
    public func value(_ form: String, _ field: String) -> String? { forms[form]?[field] }
    public mutating func set(_ form: String, _ field: String, _ value: String?) {
        guard let v = value?.nonEmpty else { return }
        forms[form, default: [:]][field] = v
    }
    public func double(_ form: String, _ field: String) -> Double? { value(form, field).flatMap(Double.init) }
    public func method(_ form: String) -> CaptureModels.Method? { value(form, "method").flatMap(CaptureModels.Method.init(rawValue:)) }
}

public protocol LastUsedStore: AnyObject {
    func load() -> LastUsed
    func save(_ l: LastUsed)
}

public final class MemoryLastUsedStore: LastUsedStore {
    public var stored = LastUsed()
    public init() {}
    public func load() -> LastUsed { stored }
    public func save(_ l: LastUsed) { stored = l }
}

/// Last-used values in a small JSON file in the app container. Not package data; losing it only costs typing.
public final class FileLastUsedStore: LastUsedStore {
    public let url: URL
    public init(url: URL) { self.url = url }
    public func load() -> LastUsed {
        guard let d = try? Data(contentsOf: url), let l = try? JSONDecoder().decode(LastUsed.self, from: d) else {
            return LastUsed()
        }
        return l
    }
    public func save(_ l: LastUsed) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? PackageJSON.encode(l).write(to: url, options: .atomic)
    }
}

/// A form that can remember some of its values for the next one.
public protocol RemembersValues {
    static var memoryKey: String { get }
    func remember(into l: inout LastUsed)
}

extension FormSaver {
    /// Save, then remember the form's values for next time.
    @discardableResult
    public func save<F: RecordForm & RemembersValues>(_ form: F, itemIDs: [String] = [],
                                                      lastUsed: LastUsedStore) throws -> SaveOutcome {
        let out = try save(form, itemIDs: itemIDs)
        var l = lastUsed.load()
        form.remember(into: &l)
        lastUsed.save(l)
        return out
    }
}

func fmt(_ d: Double?) -> String? { d.map { $0.rounded() == $0 ? String(Int($0)) : String($0) } }
