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


COMPAT = HERE / "compat" / "v0.1"  # the v0.1 validator and schemas as given to psdraft (branch claude/site-capture-v1)
V1_REF = "origin/claude/site-capture-v1"
V1_COMMIT = "196ff7c92f58041a21af259954f4c1b84618c38f"  # where the compat copy was taken from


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
        for name in ("V20261218-K7Q2M9XA", "V20261222-P3R8T2WC"):
            r = self.run_v01(V2.parent / name)
            self.assertEqual(r.returncode, 0, r.stdout[-800:])

    def test_current_validator_still_runs_the_v2_checks(self):
        c = Copy()
        try:
            c.edit_v2("photos", "IMG_010", lambda e: e["position"].__setitem__("x_ft", 20.0))
            self.assertTrue(any("differs from pose and frame" in e for e in c.errors()))
            self.assertEqual(self.run_v01(c.dir).returncode, 0, "a v0.1 reader ignores capture_v2.json")
        finally:
            c.cleanup()

    def test_v01_schemas_are_the_v1_schemas(self):
        """contracts/ and the validator's v0.1 schemas are byte-identical to the v0.1 reader's."""
        for d in (ROOT / "contracts" / "package-schema" / "v0.1", HERE / "schemas" / "v0.1"):
            names = sorted(p.name for p in d.glob("*.schema.json"))
            self.assertEqual(names, sorted(p.name for p in (COMPAT / "schemas" / "v0.1").glob("*.schema.json")))
            for n in names:
                self.assertEqual((d / n).read_bytes(), (COMPAT / "schemas" / "v0.1" / n).read_bytes(), f"{d}/{n}")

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
