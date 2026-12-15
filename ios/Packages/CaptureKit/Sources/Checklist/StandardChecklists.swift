import Foundation
import CaptureModels

// The standard checklists per job type, read from the bundled copy of shared/checklists/standard-v0.1.json
// (kept in sync by tools/checklists/sync_checklists.py). DRAFT until Aakash and a US engineer approve them (Q-07).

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

    enum CodingKeys: String, CodingKey {
        case id, section, title, how, required, requiredIfPresent = "required_if_present", values, records, why, help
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

    enum CodingKeys: String, CodingKey { case format, version, approved, jobTypes = "job_types", items, extras }

    /// Standard items then that job type's extras, in file order.
    public func items(for jobType: JobType) -> [StandardItem] { items + (extras[jobType.rawValue] ?? []) }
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
        }
        for key in file.extras.keys where JobType(rawValue: key) == nil {
            throw LoadError.invalid("extras for unknown job type \(key)")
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
