# Round 3 review (DRAFT, in progress)

Independent review of round 3 (`claude/site-capture-round3`, head `9a36c27`), on branch
`claude/site-capture-round3-review`. Written 2026-12-19. Nothing here has been tried on a device: everything on the
phone is **NEEDS DEVICE TEST**.

## Verdict (draft)

Merge after the fixes on this branch, and after the two "blocks merge" screen items below are fixed or accepted.

## Fixed so far (each with a test that failed first)

| Commit | What |
|---|---|
| 4aadff2 | Validator and plan generator export refuse NaN, Infinity and numbers too large for a float |
| afd0958 | Sheets refuse NaN, Infinity and positions beyond 10,000 ft (exit 2; a 1e12 ft beam ran the machine out of memory); label placement 3000 posts 11 s to 0.6 s |
| b90f373 | Moving the plan's origin now re-numbers placed framing with the walls (it was left behind) |
| 279835e | A framing position that is not a number or infinite is never saved |

## Verified so far

- `make test` green on round 3 head with a Linux Swift 6.0.3 toolchain: Swift 632 tests, server 227, Python suites.
- v1 server refuses the two round 3 samples that carry `visit_mode` (schema `additionalProperties`); round 3 server
  accepts every v1 sample and every round 3 sample (checked with ajv on the real schemas). v1 samples still pass the
  round 3 validator.

More to come.
