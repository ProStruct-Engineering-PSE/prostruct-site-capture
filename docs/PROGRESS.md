BUILD STATUS: IN PROGRESS

# Progress

Read this first. Update it before you finish (status by task ID, blockers, next step, session log).

## Status by task

| ID | Status | Note |
|---|---|---|
| L-01 Docs | done | |
| L-02 Repo, CI | done | `Makefile`, `.github/workflows/ci.yml` (Linux), `ios.yml` (macOS build, PR + manual only). CI not yet run on GitHub |
| L-03 CaptureModels | done | 25 Swift tests on Linux; models round-trip both samples and Utsav's answer sample |
| L-04 Schemas | done | `contracts/package-schema/v0.1/` generated from `tools/schema/build_schemas.py` |
| L-05 API contract, errors, log events, stand-ins | done | `contracts/api/openapi.yaml`, `errors.json`, `log-events.json`, `standins.json`; Swift generated; server skeleton (4 tests) |
| L-06 Sample package + validator | done | 2 made-up packages (remodel + correction); validator 26 tests incl. 18 broken-package cases |
| E-01 Standard lists (DRAFT) | done | merged; `shared/checklists/standard-v0.1.json`, 32 items + job-type extras; tests check every package value field is asked for |
| E-02 Plan gen questions | done | merged; `SampleQuestionSource` STAND-IN; `HttpQuestionSource` untested live |
| E-03 Merge, review gate, answer recorder | done | merged; Utsav's 5 sample questions end to end |
| E-04 Fable call on Bedrock | done (fake client) | merged; never called live: no AWS access (STAND-IN `fable_checklist`). Bedrock acceptance of our JSON schema unconfirmed |
| E-05 Provider + fallback | done | merged; server and Swift merge checked against one shared fixture |
| A-*, B-*, C-*, D-* | in progress | agents running in their own worktrees |
| R-* | todo | after A-E are merged |

## Stand-ins (release builds fail while any is active)

| Stand-in | Replaces | Real one from |
|---|---|---|
| `hub_auth` | Hub email-code sign-in relay | Aakash / Hub owner (H-1, Q-03) |
| `hub_projects` | Hub project list for site engineers | Aakash (H-2, Q-02) |
| `question_source` | Utsav's site question export | Utsav (Q-01) |
| `fable_checklist` | Fable call on Bedrock | Aakash: AWS access (Q-09) |
| `storage_bucket` | GCS bucket | Talha (HANDOFF §4) |
| `standard_checklist_approval` | Approved standard lists | Aakash + US engineer (Q-07) |
| `apple_team` | Company Apple Developer team | Aakash |

## Blockers

- **Push to `talhaf2/prostruct-site-capture` refused**: the repo is readable (public) but the Claude GitHub App is
  not installed on the `talhaf2` account. Talha: github.com/apps/claude/installations/select_target → talhaf2 →
  this repo. Work is committed locally on `claude/site-capture-v1` (rebased on `main`) and pushed once allowed.

## Next step

Agents A-E running. Next: check and merge each agent (run tests myself), then Agent F review, then device-test hand-off.

## Session log

- 2026-12-15: Verified Hub, psdraft, plancheck facts (read-only clones). Swift 6.0.3 installed. Docs written (L-01).
- 2026-12-15: Utsav's updated requirements and samples added. Foundation L-02..L-06 done; `make test` green.
- 2026-12-15: Branch pushed. Agent E merged after rerunning tests (Swift 58, server 42, validator 26). Fixed the
  assumed_now comparison (one shared rule: lumber actual sizes count as nominal). Contract: `questions_error_code`,
  item `required_if_present`/`question_key`/`help` (server to fill them during Agent D integration), `code` no longer
  a never-log field.
