import CaptureModels
import Foundation

/// Keeps a record's evidence in line with its values (docs/PACKAGE_SCHEMA.md §3): every null value has a reason,
/// no reason for a value that is set, `method_by_field` only for set values that differ from the main method.
enum EvidenceRules {
    static let genericReason = "Not captured"

    static func reconcile<V: RecordValues>(_ r: inout Record<V>, defaults: [String: String] = [:]) {
        let nulls = Set(r.nullValueFields())
        var reasons: [String: String] = [:]
        for f in nulls {
            reasons[f] = r.evidence.nullReasons[f] ?? defaults[f] ?? genericReason
        }
        r.evidence.nullReasons = reasons
        r.evidence.methodByField = r.evidence.methodByField.filter { f, m in
            !nulls.contains(f) && m != r.evidence.method && V.valueFields.contains(f)
        }
        if nulls.count == V.valueFields.count {
            // Every value is null: the schema allows a null method.
            r.evidence.methodByField = [:]
        }
    }
}
