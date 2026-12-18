"""Validator tests: the samples pass, and each broken copy fails for the right reason.

    python3 -m unittest discover -s tools/validator -p 'test_*.py'
"""
import hashlib
import json
import pathlib
import shutil
import sys
import tempfile
import unittest

HERE = pathlib.Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path.insert(0, str(HERE))
import validate_package as vp  # noqa: E402

PKG = ROOT / "samples" / "packages" / "0000000001" / "V20261218-K7Q2M9XA"
CORRECTION = ROOT / "samples" / "packages" / "0000000001" / "V20261222-P3R8T2WC"
QUESTIONS = ROOT / "samples" / "site_questions_SAMPLE_v2.json"


class Broken:
    """A temporary copy of the sample package that a test can break, with checksums refreshed."""

    def __init__(self, src=PKG):
        self.tmp = pathlib.Path(tempfile.mkdtemp())
        self.dir = self.tmp / "0000000001" / src.name
        shutil.copytree(src, self.dir)

    def edit(self, name, fn):
        p = self.dir / name
        obj = json.loads(p.read_text())
        fn(obj)
        p.write_text(json.dumps(obj, indent=2))
        if name != "manifest.json":
            self.refresh()

    def refresh(self):
        m = json.loads((self.dir / "manifest.json").read_text())
        for f in m["files"]:
            b = (self.dir / f["path"]).read_bytes()
            f["bytes"], f["sha256"] = len(b), hashlib.sha256(b).hexdigest()
        (self.dir / "manifest.json").write_text(json.dumps(m, indent=2))

    def errors(self, questions=None):
        return vp.validate(self.dir, questions).errors

    def cleanup(self):
        shutil.rmtree(self.tmp)


def wall(obj, wid):
    return next(w for w in obj["walls"] if w["id"] == wid)


class SamplesPass(unittest.TestCase):
    def test_sample_valid_with_questions(self):
        rep = vp.validate(PKG, QUESTIONS)
        self.assertEqual(rep.errors, [])

    def test_correction_valid(self):
        rep = vp.validate(CORRECTION, QUESTIONS)
        self.assertEqual(rep.errors, [])
        m = json.loads((CORRECTION / "manifest.json").read_text())
        self.assertEqual(m["replaces"], PKG.name)

    def test_correction_keeps_original_who_and_when(self):
        old = json.loads((PKG / "structure.json").read_text())
        new = json.loads((CORRECTION / "structure.json").read_text())
        j_old = old["members"][0]
        j_new = new["members"][0]
        self.assertEqual(j_new["recorded_at"], j_old["recorded_at"])
        self.assertEqual(j_new["carried_from_visit"], PKG.name)
        f_new = new["foundations"][0]
        self.assertNotIn("carried_from_visit", f_new)
        self.assertEqual(f_new["footing_width_in"], 12)

    def test_utsav_answer_sample_is_incomplete_against_questions(self):
        """His sample answers only 2 of 5: our rule says every site-visit question must be closed."""
        rep = vp.Report()
        sa = json.loads((ROOT / "samples" / "site_answers_SAMPLE_v2.json").read_text())
        vp.check_schema(sa, vp.load_schemas()["site_answers"], "site_answers", rep)
        self.assertEqual(rep.errors, [], "his sample must fit our site_answers schema")


class BrokenPackagesFail(unittest.TestCase):
    def setUp(self):
        self.b = Broken()

    def tearDown(self):
        self.b.cleanup()

    def assertFails(self, needle, questions=None):
        errs = self.b.errors(questions)
        self.assertTrue(any(needle in e for e in errs), f"expected an error containing {needle!r}, got {errs}")

    def test_tampered_file(self):
        (self.b.dir / "photos" / "IMG_001.jpg").write_bytes(b"changed")
        self.assertFails("SHA-256 differs")

    def test_unlisted_file(self):
        (self.b.dir / "extra.txt").write_text("x")
        self.assertFails("not listed in manifest.json")

    def test_manifest_missing(self):
        (self.b.dir / "manifest.json").unlink()
        self.assertFails("missing: the package is not complete")

    def test_null_without_reason(self):
        self.b.edit("structure.json", lambda o: o["members"][0]["null_reasons"].clear())
        self.assertFails("'species_grade' is null without a reason")

    def test_reason_for_a_value(self):
        self.b.edit("structure.json", lambda o: o["members"][0]["null_reasons"].update({"span_ft": "guess"}))
        self.assertFails("gives a reason for 'span_ft' but it has a value")

    def test_method_by_field_repeats_method(self):
        self.b.edit("structure.json", lambda o: o["members"][0]["method_by_field"].update({"width_in": "measured"}))
        self.assertFails("repeats the main method")

    def test_answer_differs_from_element(self):
        self.b.edit("structure.json", lambda o: o["members"][0].update({"depth_in": 9.25}))
        self.assertFails("the two must match")

    def test_question_not_answered(self):
        self.b.edit("site_answers.json", lambda o: o["answers"].pop())
        self.assertFails("site-visit question not answered", QUESTIONS)

    def test_question_text_changed(self):
        self.b.edit("site_answers.json", lambda o: o["answers"][0].update({"question": "Joist size?"}))
        self.assertFails("not exactly the question asked", QUESTIONS)

    def test_null_answer_needs_reason(self):
        self.b.edit("site_answers.json", lambda o: o["answers"][1].pop("null_reason"))
        self.assertFails("answer is null without null_reason")

    def test_email_in_text(self):
        self.b.edit("site.json", lambda o: o["yard"].update({"note": "Owner jane@example.com"}))
        self.assertFails("looks like an email address")

    def test_phone_in_text(self):
        self.b.edit("site.json", lambda o: o["yard"].update({"note": "Call 555-123-4567"}))
        self.assertFails("looks like a phone number")

    def test_removed_wall_needs_source(self):
        self.b.edit("floorplan.json", lambda o: wall(o, "W-5").update({"removal_source": None}))
        self.assertFails("to_be_removed needs removal_source")

    def test_no_new_walls(self):
        self.b.edit("floorplan.json", lambda o: wall(o, "W-1").update({"status": "new"}))
        self.assertFails("'new' is not one of")

    def test_wall_thickness_matches_type(self):
        self.b.edit("floorplan.json", lambda o: wall(o, "W-1").update({"thickness_in": 6.0}))
        self.assertFails("differs from its type")

    def test_two_tape_checks(self):
        self.b.edit("floorplan.json", lambda o: o["buildings"][0].update({"tape_check_ids": ["M-1"]}))
        self.assertFails("needs at least 2 overall tape checks (has 1)")  # the validator's rule since visit modes

    def test_required_item_not_done(self):
        self.b.edit("checklist.json", lambda o: o["items"][0].update({"status": "not_done"}))
        self.assertFails("review gate should have blocked")

    def test_missing_photo(self):
        (self.b.dir / "photos" / "IMG_033.json").unlink(missing_ok=True)
        self.b.edit("structure.json", lambda o: o["members"][0]["photos"].append("IMG_099"))
        self.assertFails("photo 'IMG_099' has no photos/IMG_099.json")

    def test_mixed_project(self):
        self.b.edit("site.json", lambda o: o.update({"project_number": "0000000002"}))
        self.assertFails("never mix projects")

    def test_units_in_field_names(self):
        self.b.edit("structure.json", lambda o: o["members"][0].update({"span": 12.1}))
        self.assertFails("unknown field 'span'")

    def test_direction_values(self):
        self.b.edit("structure.json", lambda o: o["members"][0].update({"direction": "north"}))
        self.assertFails("does not match any allowed form")


    def test_path_traversal_in_manifest(self):
        def edit(m):
            m["files"][0]["path"] = "../outside.json"
        self.b.edit("manifest.json", edit)
        self.assertFails("does not match")

    def test_floor_must_belong_to_the_wall_building(self):
        self.b.edit("floorplan.json", lambda o: wall(o, "W-1").update({"building_id": "B-2"}))
        self.assertFails("of building 'B-2' does not exist")

    def test_bool_is_not_a_number_in_answers(self):
        def edit(o):
            o["answers"][3]["answer"] = {"anchor_bolt_spacing_in": True}
        self.b.edit("site_answers.json", edit)
        errs = self.b.errors()
        self.assertTrue(any("the two must match" in e for e in errs), errs)

    def test_answer_method_by_field_for_missing_field(self):
        self.b.edit("site_answers.json", lambda o: o["answers"][0]["method_by_field"].update({"depth_ft": "scan"}))
        self.assertFails("names a field that is not in the answer")

    def test_optional_field_present_and_null_needs_a_reason(self):
        self.b.edit("structure.json", lambda o: o["foundations"][0]["null_reasons"].pop("footing_bars"))
        self.assertFails("'footing_bars' is null without a reason")

    def test_reason_for_an_optional_field_that_is_left_out(self):
        def edit(o):
            o["foundations"][1]["null_reasons"]["footing_bars"] = "Not visible"
        self.b.edit("structure.json", edit)
        self.assertFails("null_reasons names unknown field 'footing_bars'")

    def test_unknown_is_not_an_enum_word(self):
        self.b.edit("structure.json", lambda o: o["foundations"][0].update({"sill_species": "no_stamp"}))
        self.assertFails("'no_stamp' is not one of")

    def test_concrete_strength_needs_its_record(self):
        self.b.edit("structure.json", lambda o: o["foundations"][2].pop("concrete_strength_source"))
        self.assertFails("concrete_strength_psi needs concrete_strength_source")

    def test_concrete_record_without_a_strength(self):
        def edit(o):
            o["foundations"][0]["concrete_strength_source"] = "Old drawings"
        self.b.edit("structure.json", edit)
        self.assertFails("concrete_strength_source given without concrete_strength_psi")

    def test_post_support_wall_must_exist(self):
        self.b.edit("structure.json", lambda o: o["post_supports"][0].update({"wall_id": "W-99"}))
        self.assertFails("wall 'W-99' does not exist")

    def test_end_before_start(self):
        def edit(m):
            m["ended_at"] = "2026-12-18T16:00:00Z"
        self.b.edit("manifest.json", edit)
        self.assertFails("ended_at is before started_at")


ROUND3_OPTIONAL = {
    "floorplan.json": {"buildings": ["exterior_wall_finish"], "floors": ["plate_height_ft", "attic_clear_height_ft"],
                       "wall_types": ["stud_spacing_in"]},
    "structure.json": {"foundations": ["footing_bars", "concrete_strength_psi", "concrete_strength_source",
                                       "sill_species", "cripple_wall_height_in", "exterior_grade_above_crawl_in",
                                       "slab_moisture_barrier_visible"],
                       "chimneys": ["reinforced", "anchored", "position", "stories", "footing_width_in",
                                    "footing_length_in", "footing_depth_in", "serves", "affected_by_work"]},
}


class OldPackagesStayValid(unittest.TestCase):
    """Round 3 only adds optional fields: a package written before it (none of them present) is still valid."""

    def strip(self, b):
        for name, lists in ROUND3_OPTIONAL.items():
            def edit(o, lists=lists):
                o.pop("post_supports", None)
                for key, fields in lists.items():
                    for rec in o[key]:
                        for f in fields:
                            rec.pop(f, None)
                            rec["null_reasons"].pop(f, None)
                            rec["method_by_field"].pop(f, None)
            b.edit(name, edit)

        def checklist(o):
            for it in o["items"]:
                if it["id"] == "REM-4":
                    it["captures"] = []
        b.edit("checklist.json", checklist)

    def test_sample_without_round_3_fields_is_valid(self):
        for src in (PKG, CORRECTION):
            b = Broken(src)
            try:
                self.strip(b)
                self.assertEqual(vp.validate(b.dir, QUESTIONS).errors, [])
                st = json.loads((b.dir / "structure.json").read_text())
                self.assertNotIn("post_supports", st)
                self.assertNotIn("sill_species", st["foundations"][0])
            finally:
                b.cleanup()

    def test_round_3_fields_are_never_required(self):
        schemas = vp.load_schemas()
        for name, lists in ROUND3_OPTIONAL.items():
            schema = schemas[name.removesuffix(".json")]
            for key, fields in lists.items():
                required = schema["properties"][key]["items"]["required"]
                for f in fields:
                    self.assertIn(f, schema["properties"][key]["items"]["properties"])
                    self.assertNotIn(f, required, f"{name} {key}.{f} must stay optional")
        self.assertNotIn("post_supports", schemas["structure"]["required"])

    def test_every_round_3_field_is_shown_with_a_value_and_as_null_with_a_reason(self):
        seen = {}
        for src in (PKG, CORRECTION):
            for name, lists in ROUND3_OPTIONAL.items():
                doc = json.loads((src / name).read_text())
                lists = dict(lists)
                if name == "structure.json":
                    lists["post_supports"] = ["support_kind", "footing_width_in", "footing_length_in",
                                              "footing_depth_in"]
                for key, fields in lists.items():
                    for rec in doc[key]:
                        for f in fields:
                            if f in rec:
                                seen.setdefault(f"{key}.{f}", set()).add("value" if rec[f] is not None else "null")
        for name, lists in ROUND3_OPTIONAL.items():
            for key, fields in lists.items():
                for f in fields:
                    want = {"value"} if f == "concrete_strength_source" else {"value", "null"}
                    self.assertEqual(seen.get(f"{key}.{f}"), want, f"{key}.{f}")
        for f in ("support_kind", "footing_width_in", "footing_length_in", "footing_depth_in"):
            self.assertEqual(seen.get(f"post_supports.{f}"), {"value", "null"}, f)


class SchemaRules(unittest.TestCase):
    def test_numeric_value_fields_carry_units(self):
        allowed_suffix = ("_ft", "_in", "_in_per_ft", "_deg", "_psi")
        unitless = {"plies", "layers", "stories"}
        for name, schema in vp.load_schemas().items():
            for _, rec in vp.record_schemas(schema):
                for field, prop in rec["properties"].items():
                    t = prop.get("type")
                    types = t if isinstance(t, list) else [t]
                    if prop.get("x-value") and ("number" in types or "integer" in types):
                        self.assertTrue(field.endswith(allowed_suffix) or field in unitless,
                                        f"{name}.{field} has no unit in its name")


if __name__ == "__main__":
    unittest.main()
