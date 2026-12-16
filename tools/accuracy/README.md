# Accuracy check (acceptance A-1)

`compare.py` compares the lengths in one capture package with tape or as-built values and says whether the
package meets spec acceptance A-1: at least 95% of values within **max(1 inch, 2% of the length)**.

```
python3 tools/accuracy/compare.py <package folder> <as-built CSV>          # table
python3 tools/accuracy/compare.py <package folder> <as-built CSV> --json   # same, as JSON
```

Exit code: `0` PASS, `1` FAIL, `2` the package or CSV could not be read (missing file, bad JSON, a `floorplan.json`
or `measurements.json` that is not a JSON object, a CSV in neither UTF-8 nor Windows-1252, a missing column). Python 3.10+, standard library only.

## The CSV

One row per value to check. Lines starting with `#` are comments. The file is read as UTF-8 (the byte-order mark
Excel adds is fine) and, if that fails, as Windows-1252 (what Excel on Windows saves as "CSV").

```
element_id,field,expected,unit,note
W-3,length,39' 11 1/2",ftin,north wall
O-2,width_ft,60,in,kitchen window
R-1,ceiling_height_ft,8.04,ft,
M-1,length_ft,40' 0",ftin,tape check
```

- `element_id`: an ID from `floorplan.json` (walls, openings, rooms, floors) or `measurements.json`.
- `field`: `length` for a wall (worked out from its start and end points), otherwise the package field name.
  A field ending in `_in` is read as inches.
- `unit`: `ft` (decimal feet), `in` (decimal inches; `48 1/4` and `48-1/4` work too) or `ftin` (feet-inches text
  such as `12' 1 1/4"` or `12' 1-1/4"`). After feet, the inches must be under 12: `12' 13"` is refused as a typo.
- `note`: optional, copied into the report.
- Each element+field is checked once. The same element+field listed again with the same value (also written another
  way, `10 ft` and `120 in`) counts once and is listed under "Warnings". Listed again with a different value, it is
  one row "conflicting expected values on lines ..." that counts as **not** within tolerance.

## The report

For each row: package value, expected value, difference in inches (package minus expected, so positive means the
package is longer), tolerance and whether the row is within it. Then a summary: rows, how many within tolerance,
percent, mean and largest absolute error, PASS or FAIL.

An element that is not in the package, a value that is null in the package (shown as `null: <reason>`) or an
expected value that cannot be read is listed and counts as **not** within tolerance.

Example with made-up data: `samples/accuracy/asbuilt_SAMPLE.csv` against
`samples/packages/0000000001/V20261218-K7Q2M9XA/` (20 of 21 within tolerance, PASS). Tests: `test_compare.py` and
`test_review_b_attacks.py` (run by `make test-tools`, part of `make test`).
