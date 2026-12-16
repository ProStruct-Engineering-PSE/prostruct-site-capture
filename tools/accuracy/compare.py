#!/usr/bin/env python3
"""Compare a capture package's lengths with tape / as-built values and report the error (acceptance A-1).

    python3 tools/accuracy/compare.py <package folder> <as-built CSV> [--json] [--threshold 95]

The package folder is one visit (`<project number>/<visit id>/`) holding floorplan.json and measurements.json
(see docs/PACKAGE_SCHEMA.md). The CSV has a header row with at least `element_id,field,expected,unit`; `note` is
optional. Lines starting with `#` are comments. The CSV is read as UTF-8 (a byte-order mark is fine) and, if that
fails, as Windows-1252 (what Excel on Windows saves).

    element_id  W-3, O-2, R-1, M-1, first (a floor id) ...
    field       `length` for a wall (computed from its start and end points), otherwise a package field name such
                as width_ft, height_ft, ceiling_height_ft, length_ft (a field ending in _in is read as inches)
    expected    the tape / as-built value
    unit        ft (decimal feet), in (decimal inches) or ftin (feet-inches text, e.g. 12' 1 1/4" or 12' 1-1/4").
                `12 1/4` and `12-1/4` style fractions also work with ft and in. After feet, inches must be under 12.

The same element+field listed twice with the same expected value counts once (with a warning). Listed twice with
different expected values it is reported as a conflict and counts as NOT within tolerance.

Each row is "within tolerance" when |package - expected| <= max(1 in, 2% of the expected length) (spec A-1).
A row whose element is not in the package, whose package value is null, or whose expected value cannot be read is
reported and counts as NOT within tolerance. The run passes when at least 95% of all rows are within tolerance.

Exit code: 0 PASS, 1 FAIL, 2 the inputs could not be read. Python 3.10+, standard library only.
"""
from __future__ import annotations

import argparse
import csv
import io
import json
import math
import pathlib
import re
import sys
from dataclasses import asdict, dataclass

TOLERANCE_MIN_IN = 1.0      # spec A-1: within 1 inch ...
TOLERANCE_FRACTION = 0.02   # ... or 2% on long walls
PASS_PERCENT = 95.0
EPS = 1e-9

# Package lists searched for an element ID, in this order.
FLOORPLAN_LISTS = ("walls", "openings", "rooms", "floors", "buildings", "wall_types")
MEASUREMENT_LISTS = ("measurements",)


class InputError(Exception):
    """The package or the CSV could not be read at all (exit code 2)."""


# ---------------------------------------------------------------------------------------------------------------
# Reading lengths

_NUM = r"\d+(?:\.\d+)?"
# A whole number and a fraction may be joined by spaces or a dash: `12 1/4`, `12-1/4` (how US tapes and plans
# write it). The dash form needs a fraction after it.
_FRACTION = re.compile(
    rf"^\s*(?:(?P<whole>{_NUM})(?:\s*-\s*(?=\d+\s*/)|\s*))?(?:(?P<num>\d+)\s*/\s*(?P<den>\d+))?\s*$")
_FTIN = re.compile(
    rf"^\s*(?:(?P<feet>{_NUM})\s*(?:'|ft|feet|\u2032))?"          # 12'  or 12 ft
    rf"\s*-?\s*"                                                    # optional dash: 12'-1"
    rf"(?:(?P<inches>(?:{_NUM}(?:\s+|\s*-\s*))?(?:\d+\s*/\s*\d+)|{_NUM})\s*(?:\"|in|inches|\u2033|'')?)?\s*$"
)


def _number_with_fraction(text: str) -> float:
    """'12', '12.5', '12 1/4', '12-1/4', '1/4' -> float. Raises ValueError."""
    m = _FRACTION.match(text)
    if not m or (m.group("whole") is None and m.group("num") is None):
        raise ValueError(f"not a number: {text!r}")
    value = float(m.group("whole") or 0)
    if m.group("num") is not None:
        den = int(m.group("den"))
        if den == 0:
            raise ValueError(f"division by zero in {text!r}")
        value += int(m.group("num")) / den
    return value


def parse_feet_inches(text: str) -> float:
    """Feet-inches text such as `12' 1 1/4"`, `12' 1-1/4"`, `12'-1"`, `12'`, `3 1/2"` -> decimal feet.

    After a feet part the inches must be under 12 (`12' 13"` is a typo, not 13' 1"). Raises ValueError."""
    t = text.strip()
    if not t or ("'" not in t and '"' not in t and "\u2032" not in t and "\u2033" not in t
                 and "ft" not in t and "in" not in t):
        raise ValueError(f"not feet-inches text: {text!r}")
    m = _FTIN.match(t)
    if not m or (m.group("feet") is None and m.group("inches") is None):
        raise ValueError(f"not feet-inches text: {text!r}")
    feet = float(m.group("feet")) if m.group("feet") is not None else 0.0
    inches = _number_with_fraction(m.group("inches")) if m.group("inches") is not None else 0.0
    if m.group("feet") is not None and inches >= 12.0:
        raise ValueError(f"inches must be under 12 after feet: {text!r}")
    return feet + inches / 12.0


def parse_expected(value: str, unit: str) -> float:
    """CSV `expected` + `unit` -> decimal feet. Raises ValueError with a plain message."""
    unit = (unit or "").strip().lower()
    value = (value or "").strip()
    if not value:
        raise ValueError("expected value is empty")
    if unit in ("ft", "feet"):
        return _number_with_fraction(value)
    if unit in ("in", "inch", "inches"):
        return _number_with_fraction(value) / 12.0
    if unit in ("ftin", "ft-in", "feet-inches", ""):
        return parse_feet_inches(value)
    raise ValueError(f"unknown unit {unit!r} (use ft, in or ftin)")


def format_feet_inches(feet: float) -> str:
    """Decimal feet -> `12' 1 1/4"` rounded to the nearest 1/16 inch (how the app shows lengths)."""
    sign = "-" if feet < 0 else ""
    sixteenths = round(abs(feet) * 12 * 16)
    ft, rem = divmod(sixteenths, 12 * 16)
    whole_in, frac = divmod(rem, 16)
    text = f"{sign}{ft}' {whole_in}"
    if frac:
        g = math.gcd(frac, 16)
        text += f" {frac // g}/{16 // g}"
    return text + '"'


# ---------------------------------------------------------------------------------------------------------------
# Reading the package

def load_package(folder: pathlib.Path) -> dict[str, dict]:
    """Element ID -> record, across floorplan.json and measurements.json."""
    if not folder.is_dir():
        raise InputError(f"package folder not found: {folder}")
    elements: dict[str, dict] = {}
    for name, lists in (("floorplan.json", FLOORPLAN_LISTS), ("measurements.json", MEASUREMENT_LISTS)):
        path = folder / name
        if not path.is_file():
            raise InputError(f"{name} missing in {folder}")
        try:
            data = json.loads(path.read_text(encoding="utf-8"))
        except (OSError, ValueError) as e:
            raise InputError(f"{name}: cannot read JSON ({e})") from e
        if not isinstance(data, dict):
            raise InputError(f"{name}: expected a JSON object at the top, found {type(data).__name__}")
        for key in lists:
            items = data.get(key)
            if items is None:
                continue
            if not isinstance(items, list):
                raise InputError(f"{name}: {key!r} should be a list, found {type(items).__name__}")
            for rec in items:
                if isinstance(rec, dict) and isinstance(rec.get("id"), str):
                    elements.setdefault(rec["id"], rec)
    return elements


def _null_reason(rec: dict, field: str) -> str:
    reasons = rec.get("null_reasons") or {}
    return str(reasons.get(field) or "no reason given")


def package_value(elements: dict[str, dict], element_id: str, field: str) -> tuple[float | None, str | None]:
    """(value in feet, None) or (None, why there is no value)."""
    rec = elements.get(element_id)
    if rec is None:
        return None, "not in package"
    f = field.strip()
    if element_id.startswith("W-") and f in ("length", "length_ft"):
        start, end = rec.get("start"), rec.get("end")
        try:
            dx = float(end["x_ft"]) - float(start["x_ft"])
            dy = float(end["y_ft"]) - float(start["y_ft"])
        except (TypeError, KeyError, ValueError):
            for part in ("start", "end"):
                if rec.get(part) is None:
                    return None, f"null: {_null_reason(rec, part)}"
            return None, "null: wall start/end point incomplete"
        return math.hypot(dx, dy), None
    if f not in rec:
        return None, f"field {f!r} not in package"
    raw = rec[f]
    if raw is None:
        return None, f"null: {_null_reason(rec, f)}"
    if isinstance(raw, bool) or not isinstance(raw, (int, float)):
        return None, f"field {f!r} is not a number"
    if f.endswith("_in"):
        return float(raw) / 12.0, None
    if f.endswith("_ft"):
        return float(raw), None
    return None, f"field {f!r} is not a length (_ft or _in)"


# ---------------------------------------------------------------------------------------------------------------
# Comparing

@dataclass
class Row:
    line: int
    element_id: str
    field: str
    package_ft: float | None
    expected_ft: float | None
    difference_in: float | None    # package - expected; positive means the package is longer
    tolerance_in: float | None
    within: bool
    problem: str | None            # why the row could not be compared
    note: str


def tolerance_in(expected_ft: float) -> float:
    return max(TOLERANCE_MIN_IN, TOLERANCE_FRACTION * abs(expected_ft) * 12.0)


def read_csv(text: str) -> list[tuple[int, dict[str, str]]]:
    """Rows of the CSV with their line numbers; `#` comment lines and blank lines are skipped."""
    lines = [(i, ln) for i, ln in enumerate(text.splitlines(), start=1)
             if ln.strip() and not ln.lstrip().startswith("#")]
    if not lines:
        raise InputError("CSV has no header row")
    reader = csv.DictReader(io.StringIO("\n".join(ln for _, ln in lines)))
    try:
        header = [h.strip() for h in (reader.fieldnames or [])]
    except csv.Error as e:
        raise InputError(f"CSV cannot be read: {e}") from e
    missing = [c for c in ("element_id", "field", "expected", "unit") if c not in header]
    if missing:
        raise InputError(f"CSV header lacks column(s): {', '.join(missing)}")
    out = []
    try:
        for (line_no, _), row in zip(lines[1:], reader):
            out.append((line_no, {(k or "").strip(): (v or "").strip() for k, v in row.items() if k is not None}))
    except csv.Error as e:
        raise InputError(f"CSV cannot be read: {e}") from e
    return out


def dedupe(csv_rows: list[tuple[int, dict[str, str]]]) -> tuple[list[tuple[int, dict[str, str]]], list[str], dict[tuple[str, str], list[int]]]:
    """Each element+field is checked once.

    The same element+field listed again with the same expected value (a copy-paste) is dropped with a warning, so
    it does not count twice. Listed again with a different expected value, it is a conflict: (rows kept, warnings,
    {(element, field): line numbers}) and compare() reports the conflict as one row that is NOT within tolerance.
    """
    def key_value(r: dict[str, str]):
        try:
            return round(parse_expected(r.get("expected", ""), r.get("unit", "")), 9)
        except ValueError:
            return ("raw", r.get("expected", "").strip(), r.get("unit", "").strip().lower())

    first: dict[tuple[str, str], tuple[int, object]] = {}
    kept: list[tuple[int, dict[str, str]]] = []
    warnings: list[str] = []
    conflicts: dict[tuple[str, str], list[int]] = {}
    for line_no, r in csv_rows:
        key = (r.get("element_id", "").strip(), r.get("field", "").strip())
        value = key_value(r)
        if key not in first:
            first[key] = (line_no, value)
            kept.append((line_no, r))
            continue
        first_line, first_value = first[key]
        if value == first_value:
            warnings.append(f"line {line_no}: {key[0]} {key[1]} repeats line {first_line}; counted once")
        else:
            conflicts.setdefault(key, [first_line]).append(line_no)
            warnings.append(f"line {line_no}: {key[0]} {key[1]} has a different expected value than line "
                            f"{first_line}; reported as a conflict, not compared")
    return kept, warnings, conflicts


def compare(elements: dict[str, dict], csv_rows: list[tuple[int, dict[str, str]]],
            conflicts: dict[tuple[str, str], list[int]] | None = None) -> list[Row]:
    results = []
    conflicts = conflicts or {}
    for line_no, r in csv_rows:
        eid, field, note = r.get("element_id", ""), r.get("field", ""), r.get("note", "")
        lines = conflicts.get((eid.strip(), field.strip()))
        if lines:
            pkg, _ = package_value(elements, eid, field)
            problem = "conflicting expected values on lines " + ", ".join(str(n) for n in lines)
            results.append(Row(line_no, eid, field, pkg, None, None, None, False, problem, note))
            continue
        problem = None
        try:
            expected = parse_expected(r.get("expected", ""), r.get("unit", ""))
        except ValueError as e:
            expected, problem = None, f"bad expected value: {e}"
        pkg, why = package_value(elements, eid, field)
        problem = problem or why
        if pkg is None or expected is None:
            results.append(Row(line_no, eid, field, pkg, expected, None, None, False, problem, note))
            continue
        diff_in = (pkg - expected) * 12.0
        tol = tolerance_in(expected)
        results.append(Row(line_no, eid, field, pkg, expected, diff_in, tol, abs(diff_in) <= tol + EPS, None, note))
    return results


def summarize(rows: list[Row], threshold: float = PASS_PERCENT, warnings: list[str] | None = None) -> dict:
    compared = [r for r in rows if r.difference_in is not None]
    errors = [abs(r.difference_in) for r in compared]
    within = sum(1 for r in rows if r.within)
    percent = 100.0 * within / len(rows) if rows else 0.0
    return {
        "rows": len(rows),
        "compared": len(compared),
        "not_compared": len(rows) - len(compared),
        "within_tolerance": within,
        "percent_within": round(percent, 2),
        "mean_abs_error_in": round(sum(errors) / len(errors), 3) if errors else None,
        "max_abs_error_in": round(max(errors), 3) if errors else None,
        "threshold_percent": threshold,
        "result": "PASS" if rows and percent + EPS >= threshold else "FAIL",
        "warnings": list(warnings or []),
    }


# ---------------------------------------------------------------------------------------------------------------
# Output

def _cell_value(ft: float | None) -> str:
    return "-" if ft is None else f"{ft:.3f} ft ({format_feet_inches(ft)})"


def render_table(rows: list[Row], summary: dict) -> str:
    head = ("element", "field", "package", "expected", "diff (in)", "tol (in)", "within", "note")
    body = []
    for r in rows:
        # A missing value shows why it is missing ("not in package", "null: <reason>", "bad expected value: ...").
        body.append((
            r.element_id, r.field,
            _cell_value(r.package_ft) if r.package_ft is not None else (r.problem or "-"),
            _cell_value(r.expected_ft) if r.expected_ft is not None else (r.problem or "-"),
            "-" if r.difference_in is None else f"{r.difference_in:+.2f}",
            "-" if r.tolerance_in is None else f"{r.tolerance_in:.2f}",
            "yes" if r.within else "no",
            r.note,
        ))
    widths = [max(len(head[i]), *(len(b[i]) for b in body)) if body else len(head[i]) for i in range(len(head))]
    fmt = "  ".join(f"{{:<{w}}}" for w in widths)
    out = [fmt.format(*head).rstrip(), fmt.format(*("-" * w for w in widths))]
    out += [fmt.format(*b).rstrip() for b in body]
    s = summary
    mean = "-" if s["mean_abs_error_in"] is None else f'{s["mean_abs_error_in"]:.2f} in'
    mx = "-" if s["max_abs_error_in"] is None else f'{s["max_abs_error_in"]:.2f} in'
    out += [
        "",
        f'Rows: {s["rows"]}  compared: {s["compared"]}  not compared: {s["not_compared"]}',
        f'Within tolerance (max(1 in, 2%)): {s["within_tolerance"]} of {s["rows"]} = {s["percent_within"]:.1f}%',
        f"Mean absolute error: {mean}  max absolute error: {mx}",
        f'Result: {s["result"]} (needs {s["threshold_percent"]:g}% within tolerance)',
    ]
    if s.get("warnings"):
        out += ["", "Warnings:"] + [f"  {w}" for w in s["warnings"]]
    return "\n".join(out)


def run(package: pathlib.Path, csv_path: pathlib.Path, threshold: float = PASS_PERCENT) -> tuple[list[Row], dict]:
    try:
        raw = csv_path.read_bytes()
    except OSError as e:
        raise InputError(f"cannot read CSV: {e}") from e
    text = decode_csv(raw)
    kept, warnings, conflicts = dedupe(read_csv(text))
    rows = compare(load_package(package), kept, conflicts)
    return rows, summarize(rows, threshold, warnings)


def decode_csv(raw: bytes) -> str:
    """UTF-8 (with or without the byte-order mark Excel adds), else Windows-1252 (Excel on Windows "CSV")."""
    try:
        return raw.decode("utf-8-sig")
    except UnicodeDecodeError:
        pass
    try:
        return raw.decode("cp1252")
    except UnicodeDecodeError as e:
        raise InputError(f"CSV is neither UTF-8 nor Windows-1252 text ({e})") from e


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("package", type=pathlib.Path, help="visit folder with floorplan.json and measurements.json")
    ap.add_argument("csv", type=pathlib.Path, help="tape / as-built CSV")
    ap.add_argument("--json", action="store_true", help="print JSON instead of a table")
    ap.add_argument("--threshold", type=float, default=PASS_PERCENT, help="percent within tolerance to pass")
    args = ap.parse_args(argv)
    try:
        rows, summary = run(args.package, args.csv, args.threshold)
    except InputError as e:
        print(f"error: {e}", file=sys.stderr)
        return 2
    if args.json:
        print(json.dumps({"rows": [asdict(r) for r in rows], "summary": summary}, indent=2))
    else:
        print(render_table(rows, summary))
    return 0 if summary["result"] == "PASS" else 1


if __name__ == "__main__":
    sys.exit(main())
