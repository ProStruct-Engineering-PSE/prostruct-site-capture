"""Drawing pins (optional file drawing_pins.json, checklist `closed_by_pins`): the sample passes, packages without
the file still pass, and each broken copy fails for the right reason.

    python3 -m unittest discover -s tools/validator -p 'test_*.py'
"""
import json
import unittest

import test_validate_package as base
from test_validate_package import Broken, PKG, QUESTIONS, ROOT, vp
from test_visit_modes import STRUCTURE_ONLY, item, recount

PINNED = ROOT / "samples" / "packages" / "0000000001" / "V20270105-D7W3K9PB"


def pin(obj, n):
    return next(p for p in obj["pins"] if p["number"] == n)


class PinnedSamplePasses(unittest.TestCase):
    def test_sample(self):
        self.assertEqual(vp.validate(PINNED, QUESTIONS).errors, [])
        m = json.loads((PINNED / "manifest.json").read_text())
        self.assertEqual(m["visit_mode"], "verify_drawings")
        self.assertIn("drawing_pins.json", [f["path"] for f in m["files"]], "listed like any other file")
        dp = json.loads((PINNED / "drawing_pins.json").read_text())
        pins = dp["pins"]
        self.assertEqual({p["status"] for p in pins}, {"confirmed", "different", "cant_verify", None})
        self.assertEqual([p["number"] for p in pins], [1, 2, 3, 5, 6, 7, 8], "a deleted pin's number is not reused")
        for p in pins:
            self.assertTrue(0 <= p["x_frac"] <= 1 and 0 <= p["y_frac"] <= 1)
            self.assertTrue(p["photos"] or p.get("photo_null_reason"), p["id"])
        # Never a file name: only Hub's file ID and the version (size and last-changed time, or null with a reason).
        for d in dp["drawings"]:
            self.assertEqual(set(d), {"file_id", "kind", "pages", "bytes", "updated_at", "null_reasons"})
        self.assertNotIn(".pdf", json.dumps(dp))
        # A free note pin: no item, no status, a note.
        note = pin(dp, 8)
        self.assertIsNone(note["item_id"])
        self.assertIsNone(note["status"])
        self.assertTrue(note["note"])
        # "different": the values live in the record; the pin holds an equal copy.
        different = pin(dp, 2)
        f2 = next(f for f in json.loads((PINNED / "structure.json").read_text())["foundations"] if f["id"] == "F-2")
        self.assertEqual(different["element_ids"], ["F-2"])
        self.assertEqual(different["values"], {"anchor_bolt_spacing_in": f2["anchor_bolt_spacing_in"]})
        cl = json.loads((PINNED / "checklist.json").read_text())
        self.assertEqual(item(cl, "FN-3")["status"], "done", "done by the record, the normal way")
        self.assertNotIn("closed_by_pins", item(cl, "FN-3"))
        self.assertIn("PIN-2", item(cl, "FN-3")["captures"])
        # "confirmed": no value is typed; the item is closed with a reason that names the pin.
        fl1 = item(cl, "FL-1")
        self.assertEqual((fl1["status"], fl1["closed_by_pins"]), ("closed_with_reason", ["PIN-1"]))
        self.assertEqual(fl1["reason"], "Confirmed as drawn: pin 1 on drawing FILE-SAMPLE-1, page 3")
        self.assertIsNone(pin(dp, 1)["values"])
        # A reader can tell "confirmed against the drawing" from "could not check" by the pin's status.
        closed = {i["id"]: [pin(dp, int(c.split("-")[1]))["status"] for c in i["closed_by_pins"]]
                  for i in cl["items"] if "closed_by_pins" in i}
        self.assertEqual(closed, {"FL-1": ["confirmed"], "ST-1": ["confirmed"], "ST-3": ["confirmed"],
                                  "FR-4": ["cant_verify"]})
        # D-R3-2: every pinned item is one a drawing can show (a form or a measurement).
        for p in pins:
            if p["item_id"]:
                self.assertIn(item(cl, p["item_id"])["how"], ("form", "measurement"), p["id"])

    def test_packages_without_the_file_still_pass(self):
        for pkg in (PKG, base.CORRECTION, STRUCTURE_ONLY):
            self.assertFalse((pkg / "drawing_pins.json").exists())
            self.assertEqual(vp.validate(pkg, QUESTIONS).errors, [])

    def test_pins_are_allowed_in_any_visit_mode(self):
        """Pins are harmless in a full or structure-only visit: the file is checked the same way."""
        b = Broken(PINNED)
        self.addCleanup(b.cleanup)

        def unscope(o):
            for i in o["items"]:
                i.pop("mode_scope", None)
        b.edit("checklist.json", unscope)
        recount(b)
        b.edit("manifest.json", lambda m: m.pop("visit_mode"))
        self.assertEqual([e for e in b.errors(QUESTIONS) if "tape check" not in e], [])

    def test_empty_pin_list_is_valid(self):
        b = Broken(PINNED)
        self.addCleanup(b.cleanup)
        b.edit("drawing_pins.json", lambda o: o.update({"pins": [], "drawings": []}))

        def reopen(o):
            for i in o["items"]:
                if "closed_by_pins" in i:
                    i.pop("closed_by_pins")
                    i["reason"] = "Not checked on this visit"
                i["captures"] = [c for c in i["captures"] if not c.startswith("PIN-")]
        b.edit("checklist.json", reopen)
        self.assertEqual(b.errors(QUESTIONS), [])


class BrokenPins(unittest.TestCase):
    def setUp(self):
        self.b = Broken(PINNED)
        self.addCleanup(self.b.cleanup)

    def fails(self, text, edit=None, n=1, name="drawing_pins.json"):
        if edit is not None:
            self.b.edit(name, (lambda o: edit(pin(o, n))) if name == "drawing_pins.json" and n else edit)
        errs = self.b.errors(QUESTIONS)
        self.assertTrue(any(text in e for e in errs), f"expected an error containing {text!r}, got {errs}")

    def test_place_outside_the_page(self):
        self.fails("x_frac", lambda p: p.update({"x_frac": 1.2}))

    def test_negative_place(self):
        self.fails("y_frac", lambda p: p.update({"y_frac": -0.01}))

    def test_place_must_be_a_number(self):
        self.fails("drawing_pins.json.pins[0].x_frac", lambda p: p.update({"x_frac": None}))

    def test_page_zero(self):
        self.fails("pins[0].page: 0 is below 1", lambda p: p.update({"page": 0}))

    def test_page_past_the_end_when_pages_are_known(self):
        self.fails("page 4 is past the drawing's 3 page(s)", lambda p: p.update({"page": 4}))

    def test_page_not_checked_when_pages_are_unknown(self):
        def edit(o):
            o["drawings"][0].update({"pages": None, "null_reasons": {"pages": "The viewer could not count the pages"}})
            pin(o, 1)["page"] = 40
        self.b.edit("drawing_pins.json", edit)
        self.assertEqual(self.b.errors(QUESTIONS), [])

    def test_unknown_drawing(self):
        self.fails("drawing 'FILE-OTHER' is not in the drawings list", lambda p: p.update({"drawing_file_id": "FILE-OTHER"}))

    def test_drawing_version_null_needs_a_reason(self):
        self.fails("'bytes' is null without a reason", lambda o: o["drawings"][0].update({"bytes": None}), n=0)

    def test_drawing_reason_for_a_known_value(self):
        self.fails("gives a reason for 'pages'", n=0,
                   edit=lambda o: o["drawings"][0].update({"null_reasons": {"pages": "Not counted"}}))

    def test_drawing_listed_twice(self):
        self.fails("drawing listed twice", lambda o: o["drawings"].append(dict(o["drawings"][0])), n=0)

    def test_file_name_is_not_a_field(self):
        self.fails("unknown field 'file_name'", lambda o: o["drawings"][0].update({"file_name": "plans.pdf"}), n=0)

    def test_duplicate_pin_id(self):
        self.fails("pin ID is used twice", lambda o: o["pins"].append(dict(o["pins"][0])), n=0)

    def test_duplicate_pin_number(self):
        self.fails("pin number 1 is used twice", lambda p: p.update({"number": 1}), n=2)

    def test_id_must_match_number(self):
        self.fails("ID does not match number 1", lambda p: p.update({"id": "PIN-9"}))

    def test_unknown_item(self):
        self.fails("checklist item 'NOPE-1' is not in checklist.json", lambda p: p.update({"item_id": "NOPE-1"}))

    def test_pin_on_an_item_a_drawing_cant_show(self):
        """D-R3-2: only form and measurement items. Never location and time, a photo item or a room scan."""
        for item_id in ("ARR-3", "ARR-1", "RM-1", "UT-2"):
            with self.subTest(item_id):
                b = Broken(PINNED)
                self.addCleanup(b.cleanup)
                b.edit("drawing_pins.json", lambda o: pin(o, 1).update({"item_id": item_id}))
                errs = b.errors(QUESTIONS)
                self.assertTrue(any(f"'{item_id}'" in e and "a drawing can't show" in e for e in errs), errs)

    def test_closed_by_pins_on_an_item_a_drawing_cant_show(self):
        def edit(o):
            it = item(o, "ARR-1")
            it.update({"status": "closed_with_reason", "reason": "Confirmed as drawn: pin 1", "closed_by_pins": ["PIN-1"]})
        self.fails("a drawing can't show", edit, n=None, name="checklist.json")

    def test_unknown_status(self):
        self.fails("'maybe' is not one of", lambda p: p.update({"status": "maybe"}))

    def test_item_pin_needs_a_status(self):
        self.fails("needs a status", lambda p: p.update({"status": None}))

    def test_missing_photo(self):
        self.fails("photo 'IMG_999' has no photos/IMG_999.json", lambda p: p.update({"photos": ["IMG_999"]}))

    def test_no_photo_needs_a_reason(self):
        self.fails("add a photo or photo_null_reason", lambda p: p.update({"photos": []}))

    def test_no_photo_reason_too_short(self):
        self.fails("photo_null_reason", lambda p: p.update({"photo_null_reason": "x"}), n=3)

    def test_photo_and_no_photo_reason(self):
        self.fails("has a photo and a photo_null_reason", lambda p: p.update({"photo_null_reason": "Too dark"}))

    def test_confirmed_has_no_values(self):
        self.fails("a confirmed pin has no values", lambda p: p.update({"values": {"level_ft": 0}}))

    def test_confirmed_has_no_reason(self):
        self.fails("only a cant_verify pin has a reason", lambda p: p.update({"reason": "Looked fine"}))

    def test_cant_verify_needs_a_reason(self):
        self.fails("cant_verify needs a reason", lambda p: p.update({"reason": None}), n=3)

    def test_cant_verify_has_no_values(self):
        self.fails("a cant_verify pin has no values", lambda p: p.update({"element_ids": ["U-1"]}), n=3)

    def test_different_needs_values_or_a_note(self):
        self.fails("different needs values with element_ids, or a note",
                   lambda p: p.update({"values": None, "element_ids": [], "note": None}), n=2)

    def test_different_in_words_is_allowed(self):
        self.b.edit("drawing_pins.json", lambda o: pin(o, 2).update({"values": None, "element_ids": []}))
        self.assertEqual(self.b.errors(QUESTIONS), [])

    def test_different_values_need_their_record(self):
        self.fails("values without element_ids", lambda p: p.update({"element_ids": []}), n=2)

    def test_different_record_without_values(self):
        self.fails("copies no values", lambda p: p.update({"values": None}), n=2)

    def test_different_unknown_element(self):
        self.fails("element 'F-9' does not exist in this package", lambda p: p.update({"element_ids": ["F-9"]}), n=2)

    def test_different_values_must_equal_the_record(self):
        self.fails("'anchor_bolt_spacing_in' = 72 differs from element F-2",
                   lambda p: p.update({"values": {"anchor_bolt_spacing_in": 72}}), n=2)

    def test_true_is_not_one(self):
        """A yes/no must not match a number (Python treats True == 1)."""
        def edit(o):
            pin(o, 2).update({"element_ids": ["first"], "values": {"level_ft": False}})
        self.b.edit("drawing_pins.json", edit)
        self.b.edit("floorplan.json", lambda o: [f.update({"level_ft": 0, "method": "measured",
                                                           "null_reasons": {k: v for k, v in f["null_reasons"].items()
                                                                            if k != "level_ft"}})
                                                 for f in o["floors"] if f["id"] == "first"])
        self.fails("'level_ft' = False differs from element first")

    def test_floor_records_are_found_by_their_id(self):
        def edit(o):
            pin(o, 2).update({"element_ids": ["second"], "values": {"roof_slope_in_per_ft": 4}})
        self.b.edit("drawing_pins.json", edit)
        self.assertEqual(self.b.errors(QUESTIONS), [])

    def test_note_pin_needs_a_note(self):
        self.fails("a pin with no checklist item needs a note", lambda p: p.update({"note": None}), n=8)

    def test_note_pin_has_no_status(self):
        self.fails("has no status", lambda p: p.update({"status": "confirmed"}), n=8)

    def test_note_pin_has_no_values(self):
        self.fails("has no values, element_ids or reason", lambda p: p.update({"reason": "Because"}), n=8)

    def test_review3_office_question_is_never_pinned(self):
        """PACKAGE_SCHEMA 4c: office (plan gen) questions are never pinned; the app's pin sheet refuses it too."""
        self.b.edit("checklist.json", lambda o: item(o, "FL-1").update({"source": "plan_gen"}))
        self.fails("is an office question: those are never pinned")

    def test_wrong_visit(self):
        self.fails("visit_id V20261218-K7Q2M9XA differs", lambda o: o.update({"visit_id": "V20261218-K7Q2M9XA"}), n=0)

    def test_wrong_project(self):
        self.fails("never mix projects", lambda o: o.update({"project_number": "0000000002"}), n=0)

    def test_phone_number_in_a_note(self):
        self.fails("drawing_pins.json.pins[6].note: looks like a phone number",
                   lambda p: p.update({"note": "Owner said call 555-010-0199"}), n=8)

    def test_unknown_field(self):
        self.fails("unknown field 'x_ft'", lambda p: p.update({"x_ft": 3.5}))

    # the checklist side

    def test_closed_by_a_pin_that_does_not_exist(self):
        self.fails("closed by pin 'PIN-4', which is not in drawing_pins.json", name="checklist.json",
                   edit=lambda o: item(o, "FL-1").update({"closed_by_pins": ["PIN-4"]}))

    def test_closed_by_a_pin_about_another_item(self):
        self.fails("closed by pin 'PIN-5', which is about another item (ST-3)", name="checklist.json",
                   edit=lambda o: item(o, "FL-1").update({"closed_by_pins": ["PIN-5"]}))

    def test_closed_by_pins_only_on_a_closed_item(self):
        self.b.edit("checklist.json", lambda o: item(o, "FN-3").update({"closed_by_pins": ["PIN-2"]}))
        self.fails("closed_by_pins on an item that is not closed_with_reason")

    def test_closed_by_pins_not_empty(self):
        self.fails("needs at least 1 items", name="checklist.json",
                   edit=lambda o: item(o, "FL-1").update({"closed_by_pins": []}))

    def test_capture_names_a_missing_pin(self):
        self.fails("pin 'PIN-4' is not in drawing_pins.json", name="checklist.json",
                   edit=lambda o: item(o, "FN-3")["captures"].append("PIN-4"))

    def test_deleted_pin_leaves_its_item_dangling(self):
        self.fails("closed by pin 'PIN-1', which is not in drawing_pins.json",
                   lambda o: o["pins"].remove(pin(o, 1)), n=0)

    # the file and the manifest

    def test_file_on_disk_but_not_in_the_manifest(self):
        m = json.loads((self.b.dir / "manifest.json").read_text())
        m["files"] = [f for f in m["files"] if f["path"] != "drawing_pins.json"]
        (self.b.dir / "manifest.json").write_text(json.dumps(m, indent=2))
        self.fails("drawing_pins.json: file is not listed in manifest.json")

    def test_file_in_the_manifest_but_missing(self):
        (self.b.dir / "drawing_pins.json").unlink()
        self.fails("'drawing_pins.json' is listed but missing")

    def test_file_removed_but_items_still_closed_by_pins(self):
        (self.b.dir / "drawing_pins.json").unlink()
        m = json.loads((self.b.dir / "manifest.json").read_text())
        m["files"] = [f for f in m["files"] if f["path"] != "drawing_pins.json"]
        (self.b.dir / "manifest.json").write_text(json.dumps(m, indent=2))
        self.fails("closed by pin 'PIN-1', which is not in drawing_pins.json")

    def test_not_json(self):
        (self.b.dir / "drawing_pins.json").write_text("{not json")
        self.b.refresh()
        self.fails("drawing_pins.json: not valid JSON")

    def test_pin_file_added_to_an_old_package_is_checked_too(self):
        b = Broken()
        self.addCleanup(b.cleanup)
        (b.dir / "drawing_pins.json").write_text(json.dumps({"format_version": "0.1", "project_number": "0000000001",
                                                             "visit_id": PKG.name, "drawings": [], "pins": "none"}))
        errs = b.errors(QUESTIONS)
        self.assertTrue(any("file is not listed in manifest.json" in e for e in errs), errs)
        self.assertTrue(any("drawing_pins.json.pins: expected array" in e for e in errs), errs)


class WrongShapesNeverCrash(unittest.TestCase):
    def test_wrong_types_are_reported_not_crashed_on(self):
        """Whatever is in the file, the validator answers with errors, never with a Python exception."""
        shapes = [{"pins": None, "drawings": None}, {"pins": {}, "drawings": "x"}, {"pins": [3, None, "PIN-1"]},
                  {"pins": [{"id": ["PIN-1"], "number": "1", "item_id": ["FL-1"], "values": [1], "element_ids": "F-2",
                             "photos": None, "x_frac": "left", "y_frac": True, "page": "one",
                             "drawing_file_id": {"a": 1}, "status": 5}]},
                  {"drawings": [{"file_id": None, "null_reasons": ["pages"]}, 7]}]
        for shape in shapes:
            b = Broken(PINNED)
            self.addCleanup(b.cleanup)
            b.edit("drawing_pins.json", lambda o: o.update(shape))
            self.assertTrue(b.errors(QUESTIONS), shape)
        c = Broken(PINNED)
        self.addCleanup(c.cleanup)
        c.edit("checklist.json", lambda o: item(o, "FL-1").update({"closed_by_pins": "PIN-1", "captures": None}))
        self.assertTrue(c.errors(QUESTIONS))
        d = Broken(PINNED)
        self.addCleanup(d.cleanup)
        (d.dir / "drawing_pins.json").write_text("[1, 2]")
        d.refresh()
        self.assertTrue(any("drawing_pins.json: expected object" in e for e in d.errors(QUESTIONS)))


if __name__ == "__main__":
    unittest.main()
