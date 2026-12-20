"""Validator tests for the optional v2 additions (docs/PACKAGE_SCHEMA.md §7, D-30: only in new files).

The v2 sample passes; each broken copy fails for the right reason; v0.1 packages are untouched by the new rules.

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

BASE = ROOT / "samples" / "packages" / "0000000001"
V1 = BASE / "V20261218-K7Q2M9XA"
V2 = BASE / "V20261218-M3SH8VD2"
QUESTIONS = ROOT / "samples" / "site_questions_SAMPLE_v2.json"


class Copy:
    """A temporary copy of a sample package; every edit refreshes the manifest's sizes and checksums."""

    def __init__(self, src=V2):
        self.tmp = pathlib.Path(tempfile.mkdtemp())
        self.dir = self.tmp / "0000000001" / src.name
        shutil.copytree(src, self.dir)

    def edit(self, name, fn):
        p = self.dir / name
        obj = json.loads(p.read_text())
        fn(obj)
        p.write_text(json.dumps(obj, indent=2))
        self.refresh()

    def edit_v2(self, kind, rid, fn):
        """Edit one capture_v2.json entry (kind "photos" or "notes")."""
        self.edit("capture_v2.json", lambda o: fn(o[kind][rid]))

    def edit_text(self, name, fn):
        p = self.dir / name
        p.write_text(fn(p.read_text()))
        self.refresh()

    def add_file(self, name, content: bytes, content_type="application/octet-stream"):
        (self.dir / name).parent.mkdir(parents=True, exist_ok=True)
        (self.dir / name).write_bytes(content)
        m = self.manifest()
        m["files"].append({"path": name, "bytes": 0, "sha256": "0" * 64, "content_type": content_type})
        self.write_manifest(m)
        self.refresh()

    def remove_file(self, name):
        (self.dir / name).unlink()
        m = self.manifest()
        m["files"] = [f for f in m["files"] if f["path"] != name]
        self.write_manifest(m)

    def manifest(self):
        return json.loads((self.dir / "manifest.json").read_text())

    def write_manifest(self, m):
        (self.dir / "manifest.json").write_text(json.dumps(m, indent=2))

    def refresh(self):
        m = self.manifest()
        for f in m["files"]:
            p = self.dir / f["path"]
            if p.is_file():
                b = p.read_bytes()
                f["bytes"], f["sha256"] = len(b), hashlib.sha256(b).hexdigest()
        self.write_manifest(m)

    def errors(self, questions=QUESTIONS):
        return vp.validate(self.dir, questions).errors

    def cleanup(self):
        shutil.rmtree(self.tmp)


def rows_of(text):
    return [json.loads(line) for line in text.splitlines() if line]


def rows_text(rows):
    return "".join(json.dumps(r, separators=(",", ":")) + "\n" for r in rows)


def frame(obj, fid):
    return next(f for f in obj["frames"] if f["id"] == fid)


class V2Base(unittest.TestCase):
    src = V2

    def setUp(self):
        self.c = Copy(self.src)

    def tearDown(self):
        self.c.cleanup()

    def assertFails(self, needle):
        errs = self.c.errors()
        self.assertTrue(any(needle in e for e in errs), f"expected an error containing {needle!r}, got {errs}")


class SamplePasses(unittest.TestCase):
    def test_v2_sample_valid_with_questions(self):
        rep = vp.validate(V2, QUESTIONS)
        self.assertEqual(rep.errors, [])

    def test_v2_sample_lists_all_features_and_keeps_format_0_1(self):
        m = json.loads((V2 / "manifest.json").read_text())
        self.assertEqual(m["format_version"], "0.1")
        self.assertNotIn("capture_features", m)
        extra = json.loads((V2 / "capture_v2.json").read_text())
        self.assertEqual(extra["format"], "site-capture-v2-additions")
        self.assertEqual(extra["format_version"], "0.2-draft")
        self.assertEqual(extra["capture_features"], ["mesh", "video", "scan_frame"])
        self.assertIn("capture_v2.json", {f["path"] for f in m["files"]})

    def test_v2_sample_photos_and_notes_are_plain_v01(self):
        """D-30: every v0.1 file of the v2 sample has no new key (photos are identical to the v0.1 sample's)."""
        for p in sorted(V2.glob("photos/*.json")) + sorted(V2.glob("notes/*.json")):
            obj = json.loads(p.read_text())
            self.assertFalse({"scan_pose", "position"} & set(obj), p.name)
            self.assertFalse([k for k in obj["null_reasons"] if k in ("scan_pose", "position") or "." in k], p.name)
            twin = V1 / p.relative_to(V2)
            if twin.exists():
                self.assertEqual(p.read_bytes(), twin.read_bytes(), p.name)

    def test_v01_samples_have_no_v2_fields(self):
        for pkg in (V1, BASE / "V20261222-P3R8T2WC"):
            m = json.loads((pkg / "manifest.json").read_text())
            self.assertNotIn("capture_features", m)
            self.assertFalse((pkg / "scan_frames.json").exists())
            self.assertEqual(vp.validate(pkg, QUESTIONS).errors, [])

    def test_v2_sample_says_it_is_made_up(self):
        frames = json.loads((V2 / "scan_frames.json").read_text())
        self.assertIn("MADE-UP", frames["_note"])
        self.assertIn("PLACEHOLDER", json.loads((V2 / "meshes/MESH-1.json").read_text())["_note"])
        self.assertIn("MADE-UP", (V2 / "meshes/MESH-1.ply").read_text())

    def test_v2_sample_never_claims_4k(self):
        for p in sorted(V2.glob("video/*.json")):
            v = json.loads(p.read_text())
            self.assertLess(v["width_px"], v["requested"]["width_px"], "the sample records what the device gave")


class CaptureFeatures(V2Base):
    def test_feature_missing_from_list_fails(self):
        self.c.edit("capture_v2.json", lambda o: o["capture_features"].remove("mesh"))
        self.assertFails("does not list 'mesh'")

    def test_feature_listed_twice_fails(self):
        self.c.edit("capture_v2.json", lambda o: o["capture_features"].append("video"))
        self.assertFails("lists a feature twice")

    def test_unknown_feature_fails(self):
        self.c.edit("capture_v2.json", lambda o: o["capture_features"].append("hologram"))
        self.assertFails("is not one of")

    def test_wrong_format_name_or_version_fails(self):
        self.c.edit("capture_v2.json", lambda o: o.update({"format": "x", "format_version": "0.1"}))
        self.assertFails("capture_v2.json.format")
        self.assertFails("capture_v2.json.format_version")

    def test_photo_without_entry_fails_when_scan_frame_listed(self):
        self.c.edit("capture_v2.json", lambda o: o["photos"].pop("IMG_001"))
        self.assertFails("IMG_001 needs an entry")

    def test_entry_for_unknown_photo_fails(self):
        self.c.edit("capture_v2.json", lambda o: o["photos"].__setitem__(
            "IMG_999", {"scan_pose": None, "position": None, "null_reasons": {"scan_pose": "No AR", "position": "No AR"}}))
        self.assertFails("no photo 'IMG_999' in this package")

    def test_entry_without_position_key_fails(self):
        def drop(e):
            e.pop("position")
            e["null_reasons"].pop("position")
        self.c.edit_v2("photos", "IMG_001", drop)
        self.assertFails("missing field 'position'")

    def test_v2_files_without_capture_v2_json_fail(self):
        self.c.remove_file("capture_v2.json")
        self.assertFails("capture_v2.json: missing")

    def test_capture_features_in_manifest_is_refused(self):
        """D-30: the manifest stays exactly v0.1; capture_features lives in capture_v2.json."""
        self.c.edit("manifest.json", lambda m: m.__setitem__("capture_features", ["mesh", "video", "scan_frame"]))
        self.assertFails("unknown field 'capture_features'")

    def test_v2_keys_in_a_photo_are_refused(self):
        """D-30: photos/IMG_n.json stays exactly v0.1; scan_pose/position live in capture_v2.json."""
        def add(p):
            p["scan_pose"] = None
            p["position"] = None
        self.c.edit("photos/IMG_001.json", add)
        self.assertFails("unknown field 'scan_pose'")


class V01PackageWithV2Things(V2Base):
    src = V1

    def test_v01_package_listing_a_feature_without_files_fails(self):
        self.c.add_file("capture_v2.json", json.dumps({
            "format": "site-capture-v2-additions", "format_version": "0.2-draft", "project_number": "0000000001",
            "visit_id": "V20261218-K7Q2M9XA", "capture_features": ["mesh"], "photos": {}, "notes": {}}).encode(),
            "application/json")
        self.assertFails("lists 'mesh' but the package has no mesh scans")

    def test_v01_package_with_photo_position_but_no_feature_fails(self):
        self.c.add_file("capture_v2.json", json.dumps({
            "format": "site-capture-v2-additions", "format_version": "0.2-draft", "project_number": "0000000001",
            "visit_id": "V20261218-K7Q2M9XA", "capture_features": ["mesh"], "notes": {},
            "photos": {"IMG_001": {"scan_pose": None, "position": None,
                                   "null_reasons": {"scan_pose": "No AR session", "position": "No AR session"}}}
        }).encode(), "application/json")
        self.assertFails("does not list 'scan_frame'")


class Meshes(V2Base):
    def test_missing_ply_fails(self):
        self.c.remove_file("meshes/MESH-1.ply")
        self.assertFails("needs both its USDZ and its PLY")

    def test_missing_usdz_fails(self):
        self.c.remove_file("meshes/MESH-2.usdz")
        self.assertFails("needs both its USDZ and its PLY")

    def test_lone_mesh_file_fails(self):
        self.c.add_file("meshes/MESH-9.usdz", b"x", "model/vnd.usdz+zip")
        self.assertFails("not part of a mesh record")

    def test_listed_mesh_file_with_wrong_checksum_fails(self):
        (self.c.dir / "meshes/MESH-1.usdz").write_bytes(b"changed after the manifest was written\n")
        self.assertFails("meshes/MESH-1.usdz")

    def test_vertex_count_mismatch_fails(self):
        self.c.edit("meshes/MESH-1.json", lambda m: m.__setitem__("vertex_count", 5))
        self.assertFails("vertex_count 5 but the PLY has 4")

    def test_ply_without_units_fails(self):
        self.c.edit_text("meshes/MESH-1.ply", lambda t: t.replace("comment units m\n", ""))
        self.assertFails("comment units m")

    def test_not_a_ply_fails(self):
        self.c.edit_text("meshes/MESH-1.ply", lambda t: "hello\n")
        self.assertFails("not a PLY file")

    def test_ply_frame_differs_from_record_fails(self):
        self.c.edit_text("meshes/MESH-1.ply", lambda t: t.replace("comment frame SF-3", "comment frame SF-4"))
        self.assertFails("says frame SF-4")

    def test_scan_frame_null_without_reason_fails(self):
        self.c.edit("meshes/MESH-1.json", lambda m: m.__setitem__("scan_frame_id", None))
        self.assertFails("'scan_frame_id' is null without a reason")

    def test_coverage_null_without_reason_fails(self):
        self.c.edit("meshes/MESH-3.json", lambda m: m.__setitem__("null_reasons", {}))
        self.assertFails("'coverage' is null without a reason")

    def test_unknown_frame_fails(self):
        self.c.edit("meshes/MESH-1.json", lambda m: m.__setitem__("scan_frame_id", "SF-99"))
        self.assertFails("scan frame 'SF-99' is not in scan_frames.json")

    def test_checklist_names_missing_mesh_fails(self):
        def add(c):
            c["items"][0]["captures"].append("MESH-9")
        self.c.edit("checklist.json", add)
        self.assertFails("capture 'MESH-9' does not exist")


class Videos(V2Base):
    def edit_rows(self, name, fn):
        self.c.edit_text(name, lambda t: rows_text(fn(rows_of(t))))

    def test_time_going_backwards_fails(self):
        def back(rows):
            rows[4]["t_s"] = rows[2]["t_s"]
            return rows
        self.edit_rows("video/VID-1.poses.jsonl", back)
        self.assertFails("does not rise")

    def test_frame_count_far_from_rows_fails(self):
        self.edit_rows("video/VID-1.poses.jsonl", lambda rows: rows[:8])
        self.assertFails("8 pose rows but the video has 12 frames")

    def test_frame_count_within_tolerance_passes(self):
        self.edit_rows("video/VID-1.poses.jsonl", lambda rows: rows[:11])
        self.assertEqual(self.c.errors(), [])

    def test_skipped_frame_index_fails(self):
        def skip(rows):
            for r in rows[3:]:
                r["i"] += 1
            return rows
        self.edit_rows("video/VID-1.poses.jsonl", skip)
        self.assertFails("frame index 4, expected 3")

    def test_null_transform_without_reason_fails(self):
        def strip(rows):
            rows[8].pop("null_reason")
            return rows
        self.edit_rows("video/VID-1.poses.jsonl", strip)
        self.assertFails("transform_m is null without a null_reason")

    def test_torn_line_fails(self):
        self.c.edit_text("video/VID-1.poses.jsonl", lambda t: t + '{"i":12,"t_s":0.4,"trac')
        self.assertFails("not valid JSON")

    def test_scaled_pose_fails(self):
        def scale(rows):
            rows[2]["transform_m"][0] = 2
            return rows
        self.edit_rows("video/VID-1.poses.jsonl", scale)
        self.assertFails("not orthonormal")

    def test_tracking_lost_with_transform_fails(self):
        def lost(rows):
            rows[3]["tracking"] = "not_available"
            return rows
        self.edit_rows("video/VID-1.poses.jsonl", lost)
        self.assertFails("tracking not_available but a transform is given")

    def test_unknown_row_field_fails(self):
        def extra(rows):
            rows[0]["gps"] = [37, -122]
            return rows
        self.edit_rows("video/VID-1.poses.jsonl", extra)
        self.assertFails("unknown field 'gps'")

    def test_more_frames_than_fps_allows_fails(self):
        self.c.edit("video/VID-1.json", lambda v: v.__setitem__("duration_s", 0.1))
        self.assertFails("is more than 30 fps allows")

    def test_missing_pose_log_fails(self):
        self.c.remove_file("video/VID-2.poses.jsonl")
        self.assertFails("pose log 'video/VID-2.poses.jsonl' missing")

    def test_continues_itself_fails(self):
        self.c.edit("video/VID-2.json", lambda v: v.__setitem__("continues_video_id", "VID-2"))
        self.assertFails("is not another video")

    def test_intrinsics_null_without_reason_fails(self):
        self.c.edit("video/VID-2.json", lambda v: v.__setitem__("null_reasons", {}))
        self.assertFails("'intrinsics' is null without a reason")


class ScanFrames(V2Base):
    def test_untied_frame_without_reason_fails(self):
        self.c.edit("scan_frames.json", lambda o: frame(o, "SF-5").__setitem__("null_reasons", {}))
        self.assertFails("'to_building' is null without a reason")

    def test_tilted_tie_fails(self):
        def tilt(o):
            frame(o, "SF-3")["to_building"]["transform_m"][:12] = [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0]
        self.c.edit("scan_frames.json", tilt)
        self.assertFails("must only turn about the vertical")

    def test_two_point_without_residual_fails(self):
        self.c.edit("scan_frames.json", lambda o: frame(o, "SF-2")["to_building"].__setitem__("residual_in", None))
        self.assertFails("two_point needs residual_in")

    def test_world_map_must_equal_its_saved_frame(self):
        self.c.edit("scan_frames.json", lambda o: frame(o, "SF-4")["to_building"]["transform_m"].__setitem__(12, 9.0))
        self.assertFails("world_map: must equal the tie of SF-2")

    def test_room_in_two_frames_fails(self):
        self.c.edit("scan_frames.json", lambda o: frame(o, "SF-2")["room_ids"].append("R-1"))
        self.assertFails("room 'R-1' is also in frame")

    def test_second_reference_frame_fails(self):
        def second(o):
            t = frame(o, "SF-2")["to_building"]
            t.update({"method": "reference_frame", "residual_in": None, "reference_point_count": None})
        self.c.edit("scan_frames.json", second)
        self.assertFails("already has reference frame SF-1")

    def test_wrong_visit_fails(self):
        self.c.edit("scan_frames.json", lambda o: o.__setitem__("visit_id", "V20261218-K7Q2M9XA"))
        self.assertFails("visit_id V20261218-K7Q2M9XA differs")


class Positions(V2Base):
    def test_position_null_without_reason_fails(self):
        self.c.edit_v2("photos", "IMG_001", lambda e: e["null_reasons"].pop("position"))
        self.assertFails("'position' is null without a reason")

    def test_nested_null_without_reason_fails(self):
        self.c.edit_v2("notes", "NOTE_001", lambda e: e["null_reasons"].pop("position.heading_deg"))
        self.assertFails("'position.heading_deg' is null without a reason")

    def test_blank_reason_fails(self):
        self.c.edit_v2("photos", "IMG_001", lambda e: e["null_reasons"].__setitem__("scan_pose", "     "))
        self.assertFails("the reason for 'scan_pose' is blank")

    def test_reason_for_nested_value_fails(self):
        self.c.edit_v2("photos", "IMG_010", lambda e: e["null_reasons"].__setitem__("position.x_ft", "Not sure"))
        self.assertFails("null_reasons names unknown field 'position.x_ft'")

    def test_reason_for_a_value_fails(self):
        self.c.edit_v2("photos", "IMG_010", lambda e: e["null_reasons"].__setitem__("position", "Not sure"))
        self.assertFails("gives a reason for 'position' but it has a value")

    def test_position_that_does_not_match_pose_fails(self):
        self.c.edit_v2("photos", "IMG_010", lambda e: e["position"].__setitem__("x_ft", 20.0))
        self.assertFails("differs from pose and frame")

    def test_heading_that_does_not_match_pose_fails(self):
        self.c.edit_v2("photos", "IMG_030", lambda e: e["position"].__setitem__("heading_deg", 10.0))
        self.assertFails("heading_deg 10.0 differs")

    def test_position_in_untied_frame_fails(self):
        def place(e):
            e["position"] = {"building_id": "B-1", "x_ft": 1, "y_ft": 1, "z_ft": 0, "heading_deg": 0}
            e["null_reasons"].pop("position")
        self.c.edit_v2("photos", "IMG_019", place)
        self.assertFails("frame SF-5 is not tied to a building")

    def test_unknown_pose_frame_fails(self):
        self.c.edit_v2("photos", "IMG_010", lambda e: e["scan_pose"].__setitem__("frame_id", "SF-42"))
        self.assertFails("scan_pose frame 'SF-42' is not in scan_frames.json")

    def test_height_without_height_tie_fails(self):
        self.c.edit("scan_frames.json", lambda o: frame(o, "SF-3")["to_building"].__setitem__("vertical_tied", False))
        self.assertFails("has no height tie")


if __name__ == "__main__":
    unittest.main()
