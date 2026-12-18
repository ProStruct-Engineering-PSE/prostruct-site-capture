import Foundation
import XCTest
@testable import CaptureModels

/// Round 3 (D-CL-1): fields added after format 0.1 first shipped. They are optional, so a package from before them
/// still reads and writes back unchanged; present and null still needs a reason.
final class Round3FieldsTests: XCTestCase {
    private let ev = Evidence(method: .measured, recordedBy: "ENG-0007", recordedAt: "2026-12-18T17:00:00Z")

    private func tree<T: Encodable>(_ v: T) throws -> [String: JSONValue] {
        try XCTUnwrap(PackageJSON.tree(v).objectValue)
    }

    private func wallType(spacing: Double? = nil, reasons: [String: String] = [:]) -> Record<WallTypeValues> {
        var e = ev
        e.nullReasons = reasons
        return Record(id: "WT-1", values: WallTypeValues(thicknessIn: 4.5, includesFinishes: true, measuredAtWallID: "W-1",
                                                         measuredAtOpeningID: nil, studWidthIn: 1.5, studDepthIn: 3.5,
                                                         studSpacingIn: spacing), evidence: e)
    }

    func testAFieldNobodyRecordedIsLeftOut() throws {
        let r = wallType()
        XCTAssertNil(try tree(r)["stud_spacing_in"], "not recorded: the key is not written at all")
        XCTAssertEqual(r.evidenceProblems(), [], "and it needs no reason")
        XCTAssertEqual(r.nullValueFields(), [])
    }

    func testAValueIsWritten() throws {
        let r = wallType(spacing: 16)
        XCTAssertEqual(try tree(r)["stud_spacing_in"], .number(16))
        XCTAssertEqual(r.evidenceProblems(), [])
    }

    func testCantCheckIsNullWithAReason() throws {
        let r = wallType(reasons: ["stud_spacing_in": "Studs not visible"])
        XCTAssertEqual(try tree(r)["stud_spacing_in"], .null, "null with a reason is written as an explicit null")
        XCTAssertEqual(r.nullValueFields(), ["stud_spacing_in"])
        XCTAssertEqual(r.evidenceProblems(), [])
        let back = try JSONDecoder().decode(Record<WallTypeValues>.self, from: PackageJSON.encode(r))
        XCTAssertEqual(back, r)
    }

    func testAReasonNextToAValueIsAProblemAndTheValueIsKept() throws {
        let r = wallType(spacing: 24, reasons: ["stud_spacing_in": "Studs not visible"])
        XCTAssertEqual(try tree(r)["stud_spacing_in"], .number(24))
        XCTAssertEqual(r.evidenceProblems(), ["WT-1: reason given for 'stud_spacing_in', which has a value or is not a value field"])
    }

    func testAShortReasonIsStillRefused() {
        XCTAssertEqual(wallType(reasons: ["stud_spacing_in": "x"]).evidenceProblems(),
                       ["WT-1: the reason for 'stud_spacing_in' is too short (at least 3 characters)"])
    }

    func testAnOptionalValueAloneStillNeedsAMethod() throws {
        var f = FoundationValues(type: nil, location: "North wall", wallIDs: [])
        f.sillSpecies = .hemFir
        var e = Evidence(method: nil, recordedBy: "ENG-0007", recordedAt: "2026-12-18T17:00:00Z")
        for field in FoundationValues.valueFields where !FoundationValues.optionalValueFields.contains(field) {
            e.nullReasons[field] = "Not visible"
        }
        let r = Record(id: "F-1", values: f, evidence: e)
        XCTAssertTrue(r.hasAnyValue())
        XCTAssertEqual(r.evidenceProblems(), ["F-1: has values but no method"])
        XCTAssertEqual(try tree(r)["sill_species"], .string("hem_fir"))
        XCTAssertNil(try tree(r)["footing_bars"])
    }

    /// A v0.1 file (none of the new keys, no post_supports list) decodes and is written back key for key.
    func testAPackageFromBeforeRound3ReadsAndWritesBackUnchanged() throws {
        let optional: [String: [String]] = [
            "buildings": BuildingValues.optionalValueFields, "floors": FloorValues.optionalValueFields,
            "wall_types": WallTypeValues.optionalValueFields,
            "foundations": FoundationValues.optionalValueFields + ["concrete_strength_source"],
            "chimneys": ChimneyValues.optionalValueFields,
        ]
        func strip(_ v: JSONValue) -> JSONValue {
            guard case .object(var o) = v else { return v }
            o["post_supports"] = nil
            for (list, fields) in optional {
                guard case .array(let recs)? = o[list] else { continue }
                o[list] = .array(recs.map { rec in
                    guard case .object(var r) = rec else { return rec }
                    for f in fields { r[f] = nil }
                    for key in ["null_reasons", "method_by_field"] {
                        if case .object(var m)? = r[key] { for f in fields { m[f] = nil }; r[key] = .object(m) }
                    }
                    return .object(r)
                })
            }
            return .object(o)
        }
        for pkg in [samplePackage, correctionPackage] {
            let oldStructure = strip(try json(pkg.appendingPathComponent("structure.json")))
            let s = try JSONDecoder().decode(StructureFile.self, from: JSONEncoder().encode(oldStructure))
            XCTAssertEqual(try PackageJSON.tree(s), oldStructure)
            XCTAssertTrue(s.postSupports.isEmpty)
            XCTAssertEqual(s.foundations.flatMap { $0.evidenceProblems() } + s.chimneys.flatMap { $0.evidenceProblems() }, [])
            let oldPlan = strip(try json(pkg.appendingPathComponent("floorplan.json")))
            let f = try JSONDecoder().decode(FloorplanFile.self, from: JSONEncoder().encode(oldPlan))
            XCTAssertEqual(try PackageJSON.tree(f), oldPlan)
            XCTAssertEqual(f.buildings.flatMap { $0.evidenceProblems() } + f.floors.flatMap { $0.evidenceProblems() }
                           + f.wallTypes.flatMap { $0.evidenceProblems() }, [])
        }
    }

    /// Swift's optional value fields = the schema's x-value fields that are not `required`.
    func testOptionalValueFieldsMatchSchema() throws {
        let dir = repoRoot.appendingPathComponent("contracts/package-schema/v0.1")
        func optionalValues(_ file: String, _ list: String) throws -> (all: Set<String>, optional: Set<String>) {
            let s = try json(dir.appendingPathComponent(file))
            let items = try XCTUnwrap(s.objectValue?["properties"]?.objectValue?[list]?.objectValue?["items"]?.objectValue)
            let props = try XCTUnwrap(items["properties"]?.objectValue)
            var required = Set<String>()
            if case .array(let a)? = items["required"] { required = Set(a.compactMap(\.stringValue)) }
            let x = Set(props.compactMap { k, v in v.objectValue?["x-value"] == .bool(true) ? k : nil })
            return (x, x.subtracting(required))
        }
        let pairs: [(String, String, [String], [String])] = [
            ("floorplan.schema.json", "buildings", BuildingValues.valueFields, BuildingValues.optionalValueFields),
            ("floorplan.schema.json", "floors", FloorValues.valueFields, FloorValues.optionalValueFields),
            ("floorplan.schema.json", "wall_types", WallTypeValues.valueFields, WallTypeValues.optionalValueFields),
            ("floorplan.schema.json", "walls", WallValues.valueFields, WallValues.optionalValueFields),
            ("floorplan.schema.json", "rooms", RoomValues.valueFields, RoomValues.optionalValueFields),
            ("structure.schema.json", "members", MemberValues.valueFields, MemberValues.optionalValueFields),
            ("structure.schema.json", "foundations", FoundationValues.valueFields, FoundationValues.optionalValueFields),
            ("structure.schema.json", "chimneys", ChimneyValues.valueFields, ChimneyValues.optionalValueFields),
            ("structure.schema.json", "roofing", RoofingValues.valueFields, RoofingValues.optionalValueFields),
            ("structure.schema.json", "post_supports", PostSupportValues.valueFields, PostSupportValues.optionalValueFields),
        ]
        for (file, list, all, optional) in pairs {
            let schema = try optionalValues(file, list)
            XCTAssertEqual(schema.all, Set(all), "\(file) \(list)")
            XCTAssertEqual(schema.optional, Set(optional), "\(file) \(list): optional")
        }
        // The new list itself is optional in structure.json.
        let structure = try json(dir.appendingPathComponent("structure.schema.json"))
        guard case .array(let req)? = structure.objectValue?["required"] else { return XCTFail("schema shape") }
        XCTAssertFalse(req.contains(.string("post_supports")))
    }

    func testEnumWordsMatchSchema() throws {
        let dir = repoRoot.appendingPathComponent("contracts/package-schema/v0.1")
        func words(_ file: String, _ list: String, _ field: String) throws -> Set<String> {
            let s = try json(dir.appendingPathComponent(file))
            let p = s.objectValue?["properties"]?.objectValue?[list]?.objectValue?["items"]?.objectValue?["properties"]
            guard case .array(let e)? = p?.objectValue?[field]?.objectValue?["enum"] else { XCTFail("\(field)"); return [] }
            return Set(e.compactMap(\.stringValue))
        }
        XCTAssertEqual(try words("floorplan.schema.json", "buildings", "exterior_wall_finish"),
                       Set(ExteriorWallFinish.allCases.map(\.rawValue)))
        XCTAssertEqual(try words("structure.schema.json", "foundations", "footing_bars"), Set(FootingBars.allCases.map(\.rawValue)))
        XCTAssertEqual(try words("structure.schema.json", "foundations", "sill_species"), Set(SillSpecies.allCases.map(\.rawValue)))
        XCTAssertEqual(try words("structure.schema.json", "chimneys", "position"), Set(ChimneyPosition.allCases.map(\.rawValue)))
        XCTAssertEqual(try words("structure.schema.json", "chimneys", "material"), Set(ChimneyMaterial.allCases.map(\.rawValue)))
        XCTAssertEqual(try words("structure.schema.json", "post_supports", "support_kind"),
                       Set(PostSupportKind.allCases.map(\.rawValue)))
        // "Unknown" is never an enum word in the new fields: it is null with a reason.
        for e in ExteriorWallFinish.allCases.map(\.rawValue) + FootingBars.allCases.map(\.rawValue)
            + SillSpecies.allCases.map(\.rawValue) + PostSupportKind.allCases.map(\.rawValue) {
            XCTAssertFalse(["unknown", "cant_see", "cant_tell", "no_stamp"].contains(e), e)
        }
    }

    func testPostSupportsAreElementsOfTheVisit() throws {
        var d = VisitDraft(visitID: "V20261218-K7Q2M9XA",
                           project: ProjectRef(projectNumber: "0000000001", address: "100 Example Street (made up)",
                                               jobType: .remodel),
                           engineer: EngineerRef(engineerID: "ENG-0007", name: "Sample Engineer (fictional)"),
                           startedAt: "2026-12-18T17:00:00Z",
                           device: Manifest.Device(model: "iPad", osVersion: "18.0", appVersion: "0.1.0", appBuild: "1"),
                           standinsActive: [], checklist: [], standardListVersion: "0.1-draft",
                           fable: .init(status: .standin, schemaVersion: nil), questions: nil)
        XCTAssertNil(try tree(d.structure)["post_supports"], "an empty list is left out, as in a v0.1 package")
        var e = ev
        e.method = .seen; e.photos = ["IMG_001"]
        e.nullReasons = ["footing_width_in": "Not a footing", "footing_length_in": "Not a footing",
                         "footing_depth_in": "Not a footing"]
        let ps = Record(id: "PS-1", values: PostSupportValues(location: "North end of the kitchen wall", wallID: nil,
                                                              supportKind: .girder), evidence: e)
        XCTAssertEqual(ps.evidenceProblems(), [])
        try VisitChange.upsertPostSupport(ps).apply(to: &d)
        XCTAssertTrue(d.allElementIDs.contains("PS-1"))
        XCTAssertEqual(Identifiers.next(prefix: .postSupport, existing: Array(d.allElementIDs)), "PS-2")
        XCTAssertEqual(Identifiers.next(prefix: .post, existing: Array(d.allElementIDs)), "P-1", "PS- is not a post ID")
        XCTAssertNotNil(try tree(d.structure)["post_supports"])
        // The change survives the journal (it is written to disk and replayed after a crash).
        let replayed = try JSONDecoder().decode(VisitChange.self, from: JSONEncoder().encode(VisitChange.upsertPostSupport(ps)))
        XCTAssertEqual(replayed, .upsertPostSupport(ps))
        try VisitChange.removePhoto(id: "IMG_001").apply(to: &d)
        XCTAssertEqual(d.structure.postSupports[0].evidence.photos, [])
        try VisitChange.removeElement(id: "PS-1").apply(to: &d)
        XCTAssertTrue(d.structure.postSupports.isEmpty)
    }
}
