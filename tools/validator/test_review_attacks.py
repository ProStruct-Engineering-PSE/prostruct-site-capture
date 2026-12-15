"""R-02 (review agent F): attacks on the package validator. Tests named test_BUG_* expose a real gap and fail until
it is fixed (see the review report). The validator is lead-owned; these tests only describe the gaps.

    python3 -m unittest discover -s tools/validator -p 'test_*.py'
"""
import hashlib
import json
import pathlib
import sys
import unittest

HERE = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from test_validate_package import QUESTIONS, Broken  # noqa: E402


def answer(obj, key):
    return next(a for a in obj["answers"] if a["key"] == key)


def member(obj, mid):
    return next(m for m in obj["members"] if m["id"] == mid)


class MoreBrokenPackagesFail(unittest.TestCase):
    """Rules from the plan gen requirements that the existing tests don't cover yet. Each must fail validation."""

    def check(self, name, fn, expect, questions=QUESTIONS):
        b = Broken()
        try:
            b.edit(name, fn)
            errs = b.errors(questions)
            self.assertTrue(any(expect in e for e in errs), f"expected an error containing {expect!r}, got {errs}")
        finally:
            b.cleanup()

    def test_property_line_needs_identified_by(self):
        self.check("site.json", lambda o: o["property_lines"][0].pop("identified_by"), "identified_by")

    def test_utility_wall_null_needs_reason(self):
        def f(o):
            o["utilities"][0]["wall_id"] = None
        self.check("site.json", f, "wall_id")

    def test_utility_names_a_real_wall(self):
        self.check("site.json", lambda o: o["utilities"][0].update(wall_id="W-999"), "W-999")

    def test_north_angle_range(self):
        self.check("floorplan.json", lambda o: o["buildings"][0].update(north_angle_deg=360), "north_angle_deg")

    def test_direction_rejects_words(self):
        self.check("structure.json", lambda o: member(o, "J-1").update(direction="north"), "direction")

    def test_method_by_field_for_a_null_value(self):
        def f(o):
            member(o, "J-1")["method_by_field"]["species_grade"] = "seen"
        self.check("structure.json", f, "species_grade")

    def test_null_reason_shorter_than_3(self):
        def f(o):
            member(o, "J-1")["null_reasons"]["species_grade"] = "ab"
        self.check("structure.json", f, "too short")

    def test_photo_required_without_photo_or_reason(self):
        self.check("site_answers.json", lambda o: answer(o, "stage1:Q4").update(photos=[]), "photo_required")

    def test_choice_not_in_choices(self):
        self.check("site_answers.json", lambda o: answer(o, "stage1:Q5").update(answer={"value": "Maybe"}), "choices")

    def test_question_set_id_differs(self):
        self.check("site_answers.json", lambda o: o.update(question_set_id="QS-0000000001-999"), "question_set_id")

    def test_answer_field_missing(self):
        self.check("site_answers.json", lambda o: answer(o, "stage1:Q1")["answer"].pop("span_ft"), "span_ft")

    def test_wall_type_measured_at_unknown_wall(self):
        self.check("floorplan.json", lambda o: o["wall_types"][0].update(measured_at_wall_id="W-999"), "W-999")

    def test_address_with_email_in_manifest(self):
        self.check("manifest.json", lambda o: o.update(address="100 Example Street, owner a.person@example.com"), "email")

    def test_visited_by_name_with_phone(self):
        self.check("manifest.json", lambda o: o["visited_by"].update(name="Call 415-555-0134"), "phone")


class ValidatorGaps(unittest.TestCase):
    """Gaps: these broken packages PASS today."""

    def errors_after(self, name, fn, questions=QUESTIONS):
        b = Broken()
        try:
            b.edit(name, fn)
            return b.errors(questions)
        finally:
            b.cleanup()

    def test_fixed_floor_reference_is_checked_per_building(self):
        # A second building (detached garage) names floor "first", but only B-1 has a floor "first". Floors are
        # checked by name across all buildings, so the missing B-2 floor (level, ceiling height...) goes unnoticed.
        def f(o):
            b2 = dict(o["buildings"][0], id="B-2", name="Detached garage (made up)", floor_ids=["first"])
            o["buildings"].append(b2)
            w = dict(o["walls"][0], id="W-90", building_id="B-2")
            o["walls"].append(w)
        errs = self.errors_after("floorplan.json", f)
        self.assertTrue(any("B-2" in e and "first" in e for e in errs), errs)

    def test_fixed_manifest_path_cannot_point_outside_the_package(self):
        # The manifest path pattern allows "..", and the validator opens folder / path: a manifest can list (and the
        # validator happily hashes) a file OUTSIDE the package folder.
        b = Broken()
        try:
            outside = b.dir.parent / "outside.bin"
            outside.write_bytes(b"not part of this package")
            m = json.loads((b.dir / "manifest.json").read_text())
            m["files"].append({"path": "../outside.bin", "bytes": outside.stat().st_size,
                               "sha256": hashlib.sha256(outside.read_bytes()).hexdigest(),
                               "content_type": "application/octet-stream"})
            (b.dir / "manifest.json").write_text(json.dumps(m, indent=2))
            errs = b.errors(QUESTIONS)
            self.assertTrue(any("outside.bin" in e for e in errs), errs)
        finally:
            b.cleanup()

    def test_fixed_true_is_not_equal_to_1_in_answer_comparison(self):
        # Python's True == 1: an answer saying plies = true "matches" a joist with plies 1.
        def f(o):
            answer(o, "stage1:Q1")["answer"]["plies"] = True
        errs = self.errors_after("site_answers.json", f)
        self.assertTrue(any("plies" in e for e in errs), errs)

    def test_fixed_answer_method_by_field_checked_like_records(self):
        # In records, method_by_field may only name value fields that have a value. In answers only "repeats the
        # main method" is checked: a method for a null field, or for a field the answer doesn't have, passes.
        def f(o):
            answer(o, "stage1:Q1")["method_by_field"].update(species_grade="seen", not_a_field="scan")
        errs = self.errors_after("site_answers.json", f)
        self.assertTrue(any("species_grade" in e for e in errs), errs)
        self.assertTrue(any("not_a_field" in e for e in errs), errs)

    def test_fixed_ended_at_before_started_at(self):
        errs = self.errors_after("manifest.json", lambda o: o.update(ended_at="2026-12-18T16:00:00Z"))
        self.assertTrue(any("ended_at" in e for e in errs), errs)

    def test_fixed_blank_null_reason(self):
        # "Null only with a reason, never a guess": three spaces pass the minLength 3 rule.
        def f(o):
            member(o, "J-1")["null_reasons"]["species_grade"] = "   "
        errs = self.errors_after("structure.json", f)
        self.assertTrue(any("species_grade" in e for e in errs), errs)


if __name__ == "__main__":
    unittest.main()
