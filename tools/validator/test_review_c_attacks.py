"""Independent review C (v2): failing tests for real problems found by attacking the validator's v2 checks and the
"additive, a v0.1 reader still works" promise. Made-up data only.

    python3 -m unittest discover -s tools/validator -p 'test_review_c_*.py'
"""
import pathlib
import subprocess
import sys
import tempfile
import unittest

HERE = pathlib.Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path.insert(0, str(HERE))
from test_v2_additions import Copy, QUESTIONS, V2  # noqa: E402


# The validator and v0.1 schemas as on main just before v2 was merged (v1 + round 3, commit 0a4c3ef). Was the v1-era
# copy (196ff7c); round 3 then added optional fields and files to v0.1 on main, so the reader psdraft has today is
# main's. The promise is the same: a reader that knows nothing of v2 accepts a v2 package (D-30, docs/V2_MERGE.md).
COMPAT = HERE / "compat" / "pre-v2"
V1_COMMIT = "0a4c3efbca378e1bf37768b8ab5d72b0464c6f70"  # where the compat copy was taken from (main before v2)


class V01ReaderAttack(unittest.TestCase):
    """FIXED (D-30): v2 data lives only in new files, so a v0.1 reader still accepts a v2 package.

    Adapted from the reviewer's test: CI checks out one commit without the v1 branch, so the v0.1-era validator is a
    checked-in copy (tools/validator/compat/v0.1/, never edited). test_compat_copy_is_the_v1_validator proves the copy
    equals the v1 branch whenever that branch is available locally."""

    def run_v01(self, folder):
        tmp = pathlib.Path(tempfile.mkdtemp())
        try:
            # Run from a temp copy so the v0.1 validator can only find its own v0.1 schemas.
            subprocess.run(["cp", "-r", str(COMPAT / "validate_package.py"), str(COMPAT / "schemas"), str(tmp)],
                           check=True)
            return subprocess.run([sys.executable, "-I", str(tmp / "validate_package.py"), str(folder),
                                   "--questions", str(QUESTIONS)], capture_output=True, text=True)
        finally:
            subprocess.run(["rm", "-rf", str(tmp)])

    def test_v01_era_validator_accepts_v2_sample(self):
        r = self.run_v01(V2)
        self.assertEqual(r.returncode, 0, "v0.1-era validator rejects the v2 sample:\n" + r.stdout[-1500:])

    def test_v01_era_validator_accepts_v01_samples(self):
        # V20270119-H6G2P4ND: plangen_fields.json (D-PG-9) is a new file, so an older reader accepts it too.
        for name in ("V20261218-K7Q2M9XA", "V20261222-P3R8T2WC", "V20261229-S5N4H8ZD", "V20270105-D7W3K9PB",
                     "V20270119-H6G2P4ND"):
            r = self.run_v01(V2.parent / name)
            self.assertEqual(r.returncode, 0, r.stdout[-800:])

    def test_pre_v2_validator_accepts_round3_plus_v2_sample(self):
        """The sample with a visit mode, framing on the plan AND v2 files: a pre-v2 reader still accepts it."""
        r = self.run_v01(V2.parent / "V20270112-C4M8V2QX")
        self.assertEqual(r.returncode, 0, r.stdout[-1500:])

    def test_current_validator_still_runs_the_v2_checks(self):
        c = Copy()
        try:
            c.edit_v2("photos", "IMG_010", lambda e: e["position"].__setitem__("x_ft", 20.0))
            self.assertTrue(any("differs from pose and frame" in e for e in c.errors()))
            self.assertEqual(self.run_v01(c.dir).returncode, 0, "a v0.1 reader ignores capture_v2.json")
        finally:
            c.cleanup()

    # D-JT-2 / D-JT-6 (2026-12-20): the only changes to the v0.1 schemas since the pre-v2 copy. Both are new enum
    # values, so every package the pre-v2 reader accepts is still accepted; a package with one of them is refused by
    # the pre-v2 reader (psdraft's copy needs the new schemas first: docs/HANDOFF.md).
    NEW_JOB_TYPES = ["addition_remodel", "lbwr", "deck_patio_porch", "retaining_wall", "legalization"]
    NEW_MODE_SCOPES = ["optional_for_job_type"]

    def test_v01_schemas_are_the_v1_schemas(self):
        """contracts/ and the validator's v0.1 schemas equal the v0.1 reader's, apart from the additive D-JT values."""
        import json

        def strip(o):
            if isinstance(o, dict):
                o = {k: strip(v) for k, v in o.items()}
                if isinstance(o.get("enum"), list):
                    o["enum"] = [x for x in o["enum"] if x not in self.NEW_JOB_TYPES + self.NEW_MODE_SCOPES]
                return o
            return [strip(x) for x in o] if isinstance(o, list) else o
        for d in (ROOT / "contracts" / "package-schema" / "v0.1", HERE / "schemas" / "v0.1"):
            names = sorted(p.name for p in d.glob("*.schema.json"))
            self.assertEqual(names, sorted(p.name for p in (COMPAT / "schemas" / "v0.1").glob("*.schema.json")))
            for n in names:
                old = json.loads((COMPAT / "schemas" / "v0.1" / n).read_text())
                self.assertEqual(strip(json.loads((d / n).read_text())), old, f"{d}/{n}")
                if n not in ("manifest.schema.json", "checklist.schema.json"):
                    self.assertEqual((d / n).read_bytes(), (COMPAT / "schemas" / "v0.1" / n).read_bytes(), f"{d}/{n}")

    def test_pre_v2_reader_refuses_only_the_new_job_types(self):
        """Known and accepted (D-JT-8): a reader with the old schemas refuses a package of a new job type, and says
        why. Every older sample stays accepted (test_v01_era_validator_accepts_v01_samples)."""
        for name in ("V20270118-DK7P4R2M", "V20270119-RW3T8N6Q"):
            r = self.run_v01(V2.parent / name)
            self.assertNotEqual(r.returncode, 0, name)
            self.assertIn("job_type", r.stdout, name)

    def test_compat_copy_is_the_v1_validator(self):
        have = subprocess.run(["git", "-C", str(ROOT), "cat-file", "-e", f"{V1_COMMIT}^{{commit}}"],
                              capture_output=True).returncode == 0
        if not have:
            self.skipTest(f"v1 commit {V1_COMMIT[:9]} not in this checkout (CI clones one commit)")
        files = {"validate_package.py": "tools/validator/validate_package.py"}
        files.update({f"schemas/v0.1/{p.name}": f"tools/validator/schemas/v0.1/{p.name}"
                      for p in (COMPAT / "schemas" / "v0.1").glob("*.schema.json")})
        for local, path in files.items():
            want = subprocess.run(["git", "-C", str(ROOT), "show", f"{V1_COMMIT}:{path}"],
                                  capture_output=True, check=True).stdout
            self.assertEqual((COMPAT / local).read_bytes(), want, local)


class V2ValidatorAttacks(unittest.TestCase):
    def setUp(self):
        self.c = Copy()

    def tearDown(self):
        self.c.cleanup()

    def test_ply_body_shorter_than_header_counts(self):
        """§7.4/§7.7 'PLY header counts': only the header is read. A PLY whose header says 4 faces but whose body has
        2 (a truncated / torn write) passes, though the mesh record says face_count 4."""
        self.c.edit_text("meshes/MESH-1.ply", lambda t: "\n".join(t.rstrip("\n").split("\n")[:-2]) + "\n")
        errs = self.c.errors()
        self.assertTrue(any("MESH-1.ply" in e for e in errs), errs)

    def test_has_classification_true_but_ply_has_no_classification(self):
        """§7.4: with has_classification each face carries 'uchar classification'. Not checked: a record that claims
        classification with a PLY that has none passes."""
        self.c.edit("meshes/MESH-1.json", lambda m: m.__setitem__("has_classification", True))
        errs = self.c.errors()
        self.assertTrue(any("classification" in e for e in errs), errs)

    def test_dotted_null_reason_must_be_at_least_3_characters(self):
        """The one ≥3-character null-reason rule (v1 review fix) is skipped for dotted keys: _check_position only
        tests that 'position.heading_deg' is present, check_evidence only strip-and-length-checks top-level fields; the
        schema's minLength 3 lets four spaces through. A top-level reason of four spaces is refused.
        Adapted to D-30: the dotted reasons now live in capture_v2.json (never in notes/NOTE_n.json)."""
        self.c.edit_v2("notes", "NOTE_001", lambda e: e["null_reasons"].__setitem__("position.heading_deg", "    "))
        errs = self.c.errors()
        self.assertTrue(any("position.heading_deg" in e for e in errs), errs)


if __name__ == "__main__":
    unittest.main()
