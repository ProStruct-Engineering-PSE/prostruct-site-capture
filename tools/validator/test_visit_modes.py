"""Visit modes (manifest `visit_mode`, checklist `mode_scope`): the three modes pass, each broken copy fails.

    python3 -m unittest discover -s tools/validator -p 'test_*.py'
"""
import json
import unittest

import test_validate_package as base
from test_validate_package import Broken, PKG, QUESTIONS, ROOT, vp

STRUCTURE_ONLY = ROOT / "samples" / "packages" / "0000000001" / "V20261229-S5N4H8ZD"
NOT_NEEDED = "Not needed for a structure-only visit"


def item(obj, iid):
    return next(i for i in obj["items"] if i["id"] == iid)


def recount(b):
    """Make checklist_summary match checklist.json again (after a test changed an item on purpose)."""
    items = json.loads((b.dir / "checklist.json").read_text())["items"]
    req = [i for i in items if i["required"]]
    opt = [i for i in items if not i["required"]]

    def edit(m):
        m["checklist_summary"] = {
            "required_total": len(req), "required_done": sum(i["status"] == "done" for i in req),
            "required_closed_with_reason": sum(i["status"] == "closed_with_reason" for i in req),
            "optional_total": len(opt), "optional_done": sum(i["status"] == "done" for i in opt)}
    b.edit("manifest.json", edit)


class ThreeModesPass(unittest.TestCase):
    def test_no_visit_mode_means_full(self):
        """Both older samples have no visit_mode and no mode_scope: still valid, read as a full visit."""
        for pkg in (PKG, base.CORRECTION):
            m = json.loads((pkg / "manifest.json").read_text())
            self.assertNotIn("visit_mode", m)
            self.assertEqual(vp.validate(pkg, QUESTIONS).errors, [])

    def test_full_written_out(self):
        b = Broken()
        self.addCleanup(b.cleanup)
        b.edit("manifest.json", lambda m: m.update({"visit_mode": "full"}))
        self.assertEqual(b.errors(QUESTIONS), [])

    def test_structure_only_sample(self):
        rep = vp.validate(STRUCTURE_ONLY, QUESTIONS)
        self.assertEqual(rep.errors, [])
        m = json.loads((STRUCTURE_ONLY / "manifest.json").read_text())
        self.assertEqual(m["visit_mode"], "structure_only")
        self.assertFalse(any(f["path"].startswith("scans/") for f in m["files"]), "no room scans in this sample")
        items = json.loads((STRUCTURE_ONLY / "checklist.json").read_text())["items"]
        scoped = [i for i in items if i.get("mode_scope")]
        self.assertTrue(scoped)
        for i in scoped:
            self.assertEqual(i["mode_scope"], "optional_for_mode")
            self.assertFalse(i["required"], i["id"])
            self.assertIn(i["status"], ("done", "closed_with_reason"), i["id"])
        # A reader can tell "not needed" from "missed": the reason names the mode.
        self.assertEqual({i["reason"] for i in scoped if i["status"] == "closed_with_reason"}, {NOT_NEEDED})
        # Done anyway stays done.
        self.assertEqual(sorted(i["id"] for i in scoped if i["status"] == "done"), ["ST-2", "ST-4", "UT-1"])
        # Office questions and job-type extras are never out of scope.
        for i in items:
            if i["source"] != "standard" or i["id"].startswith(("REM-", "ADU-", "GC-", "ADD-")):
                self.assertNotIn("mode_scope", i, i["id"])
                self.assertTrue(i["required"], i["id"])
        # The summary counts follow the split: mode-optional items count as optional.
        s = m["checklist_summary"]
        self.assertEqual(s["required_total"], sum(i["required"] for i in items))
        self.assertEqual(s["optional_total"], sum(not i["required"] for i in items))
        self.assertEqual(s["required_total"] + s["optional_total"], len(items))

    def test_verify_drawings(self):
        """The mode with room scans optional: the scan items closed with the mode's reason, the rest as in a full visit."""
        b = Broken(STRUCTURE_ONLY)
        self.addCleanup(b.cleanup)

        def edit(o):
            for i in o["items"]:
                if i.get("mode_scope") and i["section"] not in ("Rooms", "Walls", "Wall types") and i["id"] != "BLD-3":
                    # Site, utilities and floor levels are needed in this mode: closed by the engineer, not the mode.
                    i.pop("mode_scope")
                    i["required"] = True
                    if i["status"] == "closed_with_reason":
                        i["reason"] = "Shown on the existing drawings"
                elif i.get("mode_scope") and i["status"] == "closed_with_reason":
                    i["reason"] = "Not needed for a check-existing-drawings visit"
        b.edit("checklist.json", edit)
        recount(b)
        b.edit("manifest.json", lambda m: m.update({"visit_mode": "verify_drawings"}))
        self.assertEqual(b.errors(QUESTIONS), [])
        # And a package with every item done is valid in this mode too (nothing has to be out of scope).
        full = Broken()
        self.addCleanup(full.cleanup)
        full.edit("manifest.json", lambda m: m.update({"visit_mode": "verify_drawings"}))
        self.assertEqual(full.errors(QUESTIONS), [])


class BrokenModes(unittest.TestCase):
    def setUp(self):
        self.b = Broken(STRUCTURE_ONLY)
        self.addCleanup(self.b.cleanup)

    def assertFails(self, text, questions=QUESTIONS):
        errs = self.b.errors(questions)
        self.assertTrue(any(text in e for e in errs), f"expected an error containing {text!r}, got {errs}")

    def test_unknown_mode(self):
        self.b.edit("manifest.json", lambda m: m.update({"visit_mode": "quick_look"}))
        self.assertFails("manifest.json.visit_mode: 'quick_look' is not one of")

    def test_mode_must_be_text(self):
        self.b.edit("manifest.json", lambda m: m.update({"visit_mode": None}))
        self.assertFails("manifest.json.visit_mode")

    def test_mode_scope_in_a_full_visit(self):
        self.b.edit("manifest.json", lambda m: m.update({"visit_mode": "full"}))
        self.assertFails("mode_scope on an item, but the visit mode is full")

    def test_mode_scope_without_a_visit_mode(self):
        self.b.edit("manifest.json", lambda m: m.pop("visit_mode"))
        self.assertFails("mode_scope on an item, but the visit mode is full (or not given)")

    def test_unknown_mode_scope(self):
        self.b.edit("checklist.json", lambda o: item(o, "RM-1").update({"mode_scope": "skipped"}))
        self.assertFails("mode_scope: 'skipped' is not one of")

    def test_mode_scope_on_a_required_item(self):
        self.b.edit("checklist.json", lambda o: item(o, "RM-1").update({"required": True}))
        recount(self.b)
        self.assertFails("checklist.json RM-1: mode_scope on a required item")

    def test_out_of_scope_item_left_not_done(self):
        self.b.edit("checklist.json", lambda o: item(o, "RM-1").update({"status": "not_done", "reason": None}))
        self.assertFails("checklist.json RM-1: out of scope for the visit mode but not_done")

    def test_out_of_scope_item_closed_without_a_reason(self):
        self.b.edit("checklist.json", lambda o: item(o, "RM-1").update({"reason": None}))
        self.assertFails("checklist.json RM-1: closed_with_reason without a reason")
        self.b.edit("checklist.json", lambda o: item(o, "RM-1").update({"reason": " ."}))
        self.assertFails("checklist.json RM-1: out of scope for the visit mode but closed without a reason")

    def test_summary_must_follow_the_required_optional_split(self):
        """Dropping mode_scope and making the item required again without recounting: the summary no longer fits."""
        def edit(o):
            i = item(o, "RM-1")
            i.pop("mode_scope")
            i["required"] = True
        self.b.edit("checklist.json", edit)
        self.assertFails("manifest.json checklist_summary: required_total")
        self.assertFails("manifest.json checklist_summary: optional_total")

    def test_site_record_without_a_wall_needs_a_reason(self):
        """No room scan: the wall a distance was taped from is null WITH a reason (the sample), never just null."""
        site = json.loads((STRUCTURE_ONLY / "site.json").read_text())
        self.assertIsNone(site["property_lines"][0]["from_wall_id"])
        self.assertEqual(site["property_lines"][0]["null_reasons"]["from_wall_id"], "No room scan in this visit")
        self.b.edit("site.json", lambda o: o["property_lines"][0]["null_reasons"].pop("from_wall_id"))
        self.assertFails("'from_wall_id' is null without a reason")

    def test_a_wall_reason_next_to_a_wall_is_refused(self):
        full = Broken()
        self.addCleanup(full.cleanup)
        full.edit("site.json", lambda o: o["ground_slopes"][0]["null_reasons"].update({"near_wall_id": "No room scan"}))
        errs = full.errors(QUESTIONS)
        self.assertTrue(any("gives a reason for 'near_wall_id' but it has a value" in e for e in errs), errs)

    def test_null_wall_with_a_reason_is_fine_in_any_mode_and_asks_for_no_method(self):
        """A record with nothing but the (missing) wall has no value, so it needs no method: the wall is a link."""
        full = Broken()
        self.addCleanup(full.cleanup)

        def edit(o):
            for key, field in (("ground_slopes", "near_wall_id"), ("property_lines", "from_wall_id"),
                               ("nearby_structures", "from_wall_id")):
                for rec in o[key]:
                    rec[field] = None
                    rec["null_reasons"][field] = "Wall not in any scanned room"
        full.edit("site.json", edit)
        self.assertEqual(full.errors(QUESTIONS), [])

    def test_a_required_item_still_cannot_be_missed_in_a_mode(self):
        self.b.edit("checklist.json", lambda o: item(o, "FN-1").update({"status": "not_done"}))
        recount(self.b)
        self.assertFails("checklist.json FN-1: required item not done and no reason")

    def test_tape_checks_only_optional_when_the_mode_says_so(self):
        """No tape checks is fine here because BLD-3 is out of scope; take that away and the building needs 2."""
        def edit(o):
            i = item(o, "BLD-3")
            i.pop("mode_scope")
            i.update({"required": True})
        self.b.edit("checklist.json", edit)
        recount(self.b)
        self.assertFails("building B-1: needs at least 2 overall tape checks (has 0)")


class Review3WhichItemsAModeMayDrop(unittest.TestCase):
    """Round 3 review: `mode_scope` is only believed on an item the mode really makes optional (D-MODE-2)."""

    def setUp(self):
        self.b = Broken(STRUCTURE_ONLY)
        self.addCleanup(self.b.cleanup)

    def scope(self, iid):
        self.b.edit("checklist.json", lambda o: item(o, iid).update(
            {"mode_scope": "optional_for_mode", "required": False, "status": "closed_with_reason",
             "reason": NOT_NEEDED, "captures": []}))
        recount(self.b)

    def assertRefused(self, iid):
        errs = self.b.errors(QUESTIONS)
        self.assertTrue(any(f"checklist.json {iid}: mode_scope on an item that" in e for e in errs), errs)

    def test_review3_structure_only_cannot_drop_a_foundation_item(self):
        """Foundation is what a structure-only visit is for: FN-1 marked 'not needed' is a missed item in disguise."""
        self.scope("FN-1")
        self.assertRefused("FN-1")

    def test_review3_plate_height_stays_needed_in_a_structure_only_visit(self):
        self.scope("FL-2")
        self.assertRefused("FL-2")

    def test_review3_job_type_extras_and_office_questions_cannot_be_dropped(self):
        items = json.loads((STRUCTURE_ONLY / "checklist.json").read_text())["items"]
        extra = next(i["id"] for i in items if i["id"].startswith(("REM-", "ADU-", "GC-", "ADD-")))
        office = next(i["id"] for i in items if i["source"] == "plan_gen")
        for iid in (extra, office):
            self.scope(iid)
            self.assertRefused(iid)

    def test_review3_verify_drawings_cannot_drop_site_or_utilities(self):
        """The sample's Site and Utilities scopes are right for structure only, wrong for check-existing-drawings."""
        self.b.edit("manifest.json", lambda m: m.update({"visit_mode": "verify_drawings"}))
        errs = self.b.errors(QUESTIONS)
        for iid in ("ST-1", "UT-2", "FL-1"):
            self.assertTrue(any(f"checklist.json {iid}: mode_scope on an item that" in e for e in errs), errs)
        for iid in ("RM-1", "WT-1", "BLD-3"):
            self.assertFalse(any(f"checklist.json {iid}: mode_scope" in e for e in errs), errs)

    def test_review3_validator_and_app_use_the_same_table(self):
        """The validator's table is a copy of the app's one rule (VisitModeRules in VisitMode.swift)."""
        import re
        swift = (ROOT / "ios/Packages/CaptureKit/Sources/CaptureModels/VisitMode.swift").read_text()

        def names(var):
            m = re.search(rf"static let {var}: Set<String> = \[([^\]]*)\]", swift)
            self.assertIsNotNone(m, var)
            return set(re.findall(r'"([^"]+)"', m.group(1)))
        scan, extra = names("scanSections"), names("structureOnlyExtraSections")
        self.assertEqual(vp.MODE_OPTIONAL_SECTIONS, {"full": set(), "structure_only": scan | extra, "verify_drawings": scan})
        self.assertEqual(vp.MODE_OPTIONAL_ITEMS, names("scanItemIDs"))
        self.assertEqual(vp.MODE_ALWAYS_NEEDED_ITEMS, names("alwaysNeededItemIDs"))


DECK = ROOT / "samples" / "packages" / "0000000001" / "V20270118-DK7P4R2M"
RETAINING = ROOT / "samples" / "packages" / "0000000001" / "V20270119-RW3T8N6Q"


class JobTypeScope(unittest.TestCase):
    """D-JT-6: a deck-only or retaining-wall-only visit marks the house's items optional_for_job_type, in any mode."""

    def test_samples_pass_and_say_why(self):
        for pkg, job, reason in ((DECK, "deck_patio_porch", "Not needed for a deck/patio/porch visit"),
                                 (RETAINING, "retaining_wall", "Not needed for a retaining wall visit")):
            self.assertEqual(vp.validate(pkg, QUESTIONS).errors, [], pkg.name)
            cl = json.loads((pkg / "checklist.json").read_text())
            self.assertEqual(cl["job_type"], job)
            self.assertEqual(json.loads((pkg / "manifest.json").read_text())["job_type"], job)
            scoped = [i for i in cl["items"] if i.get("mode_scope") == "optional_for_job_type"]
            self.assertTrue(scoped)
            for i in scoped:
                self.assertFalse(i["required"], i["id"])
                if i["status"] == "closed_with_reason":
                    self.assertEqual(i["reason"], reason, i["id"])

    def _copy(self, pkg):
        b = Broken(pkg)
        self.addCleanup(b.cleanup)
        return b

    def test_marker_on_an_item_the_job_type_needs_fails(self):
        b = self._copy(DECK)
        b.edit("checklist.json", lambda c: item(c, "DCK-1").update(
            {"required": False, "mode_scope": "optional_for_job_type"}))
        recount(b)
        self.assertTrue(any("checklist.json DCK-1: mode_scope optional_for_job_type" in e for e in b.errors(QUESTIONS)))

    def test_marker_under_another_job_type_fails(self):
        b = self._copy(DECK)
        b.edit("checklist.json", lambda c: c.update({"job_type": "remodel"}))
        errs = b.errors(QUESTIONS)
        self.assertTrue(any("checklist.json RM-1: mode_scope optional_for_job_type" in e for e in errs), errs)

    def test_marker_on_a_required_or_not_done_item_fails(self):
        b = self._copy(DECK)
        b.edit("checklist.json", lambda c: item(c, "RM-1").update({"required": True}))
        recount(b)
        self.assertTrue(any("RM-1: mode_scope on a required item" in e for e in b.errors(QUESTIONS)))
        b2 = self._copy(DECK)
        b2.edit("checklist.json", lambda c: item(c, "RM-1").update({"status": "not_done", "reason": None}))
        recount(b2)
        self.assertTrue(any("RM-1" in e and "not_done" in e for e in b2.errors(QUESTIONS)))

    def test_retaining_wall_may_drop_the_wall_finish_but_a_deck_may_not(self):
        rw = {"id": "BLD-4", "source": "standard", "section": "Building"}
        self.assertTrue(vp.job_type_may_drop(rw, "retaining_wall"))
        self.assertFalse(vp.job_type_may_drop(rw, "deck_patio_porch"))
        for job in ("adu", "addition", "remodel", "addition_remodel", "lbwr", "legalization", "garage_conversion", None):
            self.assertFalse(vp.job_type_may_drop({"id": "RM-1", "source": "standard", "section": "Rooms"}, job), job)
        self.assertFalse(vp.job_type_may_drop({"id": "FB-1", "source": "fable", "section": "Rooms"}, "deck_patio_porch"))

    def test_unknown_job_type_and_marker_fail_the_schema(self):
        b = self._copy(DECK)
        b.edit("checklist.json", lambda c: c.update({"job_type": "swimming_pool"}))
        self.assertTrue(b.errors(QUESTIONS))
        b2 = self._copy(DECK)
        b2.edit("checklist.json", lambda c: item(c, "RM-1").update({"mode_scope": "optional_for_reasons"}))
        self.assertTrue(b2.errors(QUESTIONS))

    def test_validator_and_app_use_the_same_job_type_table(self):
        """The validator's table is a copy of the app's one rule (JobTypeRules in VisitMode.swift)."""
        import re
        swift = (ROOT / "ios/Packages/CaptureKit/Sources/CaptureModels/VisitMode.swift").read_text()

        def names(var):
            m = re.search(rf"static let {var}: Set<String> = \[([^\]]*)\]", swift)
            self.assertIsNotNone(m, var)
            return set(re.findall(r'"([^"]+)"', m.group(1)))
        outside = names("outsideOnlySections")
        self.assertEqual(vp.JOB_TYPE_OPTIONAL, {"deck_patio_porch": (outside, names("deckOptionalItemIDs")),
                                                "retaining_wall": (outside, names("retainingWallOptionalItemIDs"))})


if __name__ == "__main__":
    unittest.main()
