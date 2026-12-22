import Foundation
import CaptureModels

// The standard checklists per job type, read from the bundled copy of shared/checklists/standard-v0.1.json
// (kept in sync by tools/checklists/sync_checklists.py). DRAFT until Aakash and a US engineer approve them (Q-07).

/// Which plan generator field a package field feeds (round 3). Kept with the checklist item that asks for the field;
/// never shown to the engineer and never sent in a checklist to the app's screens. The export to the plan generator
/// reads it.
public struct PlanGenMapEntry: Codable, Equatable, Sendable {
    /// "<file>.<list>", one of the item's `records`, e.g. "structure.foundations".
    public var record: String
    /// The package field name, one of the item's `values`.
    public var field: String
    /// The plan generator's field path, or nil when only a description in words is known (`hint`).
    public var path: String?
    public var hint: String?

    /// The only paths known so far. `chimneys[].<field>`: the export fills in the chimney's index.
    public static let knownPaths: Set<String> = [
        "finishes.exterior_wall", "materials.sill_species", "existing_footings.width_in",
        "existing_footings.depth_in", "existing_footings.bars", "materials.concrete_fc_existing_psi",
    ]
    public static let chimneyPrefix = "chimneys[]."

    public static func isKnownPath(_ p: String) -> Bool {
        if knownPaths.contains(p) { return true }
        guard p.hasPrefix(chimneyPrefix) else { return false }
        let field = p.dropFirst(chimneyPrefix.count)
        return !field.isEmpty && field.allSatisfy { $0.isLowercase || $0.isNumber || $0 == "_" }
    }
}

/// One standard item as written in the shared JSON, with the help text and the package records it fills.
public struct StandardItem: Codable, Equatable, Sendable {
    public var id: String
    public var section: String
    public var title: String
    public var how: ChecklistFile.How
    public var required: Bool
    /// "R if present": closing it as "not present" is a valid reason.
    public var requiredIfPresent: Bool
    /// Package field names the item asks for (docs/PACKAGE_SCHEMA.md).
    public var values: [String]
    /// Where those fields live: "<file>.<list>", e.g. "structure.members", or "<file>" for top-level fields.
    public var records: [String]
    public var why: String
    /// Short help shown to the engineer.
    public var help: String
    /// Plan generator field paths for some of the item's fields. Not shown to the engineer; not part of `entry`.
    public var plangenMap: [PlanGenMapEntry]?

    enum CodingKeys: String, CodingKey {
        case id, section, title, how, required, requiredIfPresent = "required_if_present", values, records, why, help
        case plangenMap = "plangen_map"
    }

    /// The item as the visit's checklist holds it.
    public var entry: ChecklistEntry {
        ChecklistEntry(id: id, source: .standard, section: section, title: title, how: how, values: values, why: why,
                       required: required, requiredIfPresent: requiredIfPresent)
    }
}

/// The whole shared file.
public struct StandardChecklistFile: Codable, Equatable, Sendable {
    public var format: String
    public var version: String
    /// false while DRAFT.
    public var approved: Bool
    public var jobTypes: [JobType]
    /// Items for every job type.
    public var items: [StandardItem]
    /// Extra items per job type, keyed by the job type's JSON name.
    public var extras: [String: [StandardItem]]
    /// D-JT-2: job types that also get other job types' extras (`addition_remodel`: addition + remodel). Optional.
    public var extrasFrom: [String: [String]]?

    enum CodingKeys: String, CodingKey {
        case format, version, approved, jobTypes = "job_types", items, extras, extrasFrom = "extras_from"
    }

    /// Standard items then that job type's extras, in file order.
    public func items(for jobType: JobType) -> [StandardItem] { items + extras(for: jobType) }

    /// A job type's extras: its own, then those of each job type in `extras_from`, each item once (D-JT-2).
    public func extras(for jobType: JobType) -> [StandardItem] {
        let all = (extras[jobType.rawValue] ?? []) + (extrasFrom?[jobType.rawValue] ?? []).flatMap { extras[$0] ?? [] }
        var seen = Set<String>()
        return all.filter { seen.insert($0.id).inserted }
    }

    /// Every plan generator mapping in the file, with the item that carries it.
    public var planGenMap: [(itemID: String, entry: PlanGenMapEntry)] {
        (items + JobType.allCases.flatMap { extras[$0.rawValue] ?? [] }).flatMap { i in
            (i.plangenMap ?? []).map { (i.id, $0) }
        }
    }
}

public enum StandardChecklists {
    /// The bundled file in use (Resources/standard-v0.1.json).
    public static let currentResource = "standard-v0.1"
    public static let format = "standard-checklist"

    public enum LoadError: Error, Equatable {
        case missingResource(String)
        case invalid(String)
    }

    /// Read and check a standard checklist file.
    public static func decode(_ data: Data) throws -> StandardChecklistFile {
        let file: StandardChecklistFile
        do { file = try JSONDecoder().decode(StandardChecklistFile.self, from: data) } catch {
            throw LoadError.invalid("\(error)")
        }
        guard file.format == format else { throw LoadError.invalid("format is \(file.format), expected \(format)") }
        var seen = Set<String>()
        for item in file.items + file.extras.values.flatMap({ $0 }) {
            guard seen.insert(item.id).inserted else { throw LoadError.invalid("item id \(item.id) appears twice") }
            for m in item.plangenMap ?? [] {
                guard item.records.contains(m.record), item.values.contains(m.field) else {
                    throw LoadError.invalid("\(item.id): plangen_map names \(m.record).\(m.field), which the item does not ask for")
                }
                if let p = m.path {
                    guard PlanGenMapEntry.isKnownPath(p) else {
                        throw LoadError.invalid("\(item.id): plangen_map path \(p) is not a known plan generator path")
                    }
                } else if (m.hint ?? "").trimmingCharacters(in: .whitespaces).isEmpty {
                    throw LoadError.invalid("\(item.id): plangen_map for \(m.field) needs a path or a hint")
                }
            }
        }
        for key in file.extras.keys where JobType(rawValue: key) == nil {
            throw LoadError.invalid("extras for unknown job type \(key)")
        }
        for (key, from) in file.extrasFrom ?? [:] {
            guard JobType(rawValue: key) != nil else { throw LoadError.invalid("extras_from for unknown job type \(key)") }
            for src in from {
                guard JobType(rawValue: src) != nil else {
                    throw LoadError.invalid("\(key) takes extras from unknown job type \(src)")
                }
                guard file.extrasFrom?[src] == nil else {
                    throw LoadError.invalid("\(key) takes extras from \(src), which takes them from others")
                }
            }
        }
        for jt in JobType.allCases where !file.jobTypes.contains(jt) {
            throw LoadError.invalid("job type \(jt.rawValue) has no list")
        }
        return file
    }

    /// The bundled file (works offline).
    public static func bundledFile(_ name: String = currentResource) throws -> StandardChecklistFile {
        guard let url = Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Resources") else {
            throw LoadError.missingResource(name)
        }
        return try decode(try Data(contentsOf: url))
    }

    /// Full definitions (with help text) for a job type: standard items, then that job type's extras.
    public static func items(for jobType: JobType) throws -> [StandardItem] {
        try bundledFile().items(for: jobType)
    }

    /// The standard checklist for a job type, as checklist entries, with the list version
    /// (written to checklist.json as `standard_list_version`).
    public static func list(for jobType: JobType) throws -> (version: String, items: [ChecklistEntry]) {
        let file = try bundledFile()
        return (file.version, file.items(for: jobType).map(\.entry))
    }
}
