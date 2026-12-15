BUILD STATUS: IN PROGRESS

# Progress

Read this first. Update it before you finish (status by task ID, blockers, next step, session log).

## Status by task

| ID | Status | Note |
|---|---|---|
| L-01 Docs | done | |
| L-02 Repo, CI | todo | |
| L-03 CaptureModels | todo | |
| L-04 Schemas | todo | |
| L-05 API contract, errors, log events, stand-ins | todo | |
| L-06 Sample package + validator | todo | |
| A-*, B-*, C-*, D-*, E-*, R-* | todo | start after L-* committed |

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

- **GitHub repo `talhaf2/prostruct-site-capture` not found by this session.** Work is committed locally on
  `claude/site-capture-v1` and pushed when the repo is visible. Talha: add the repo to the Claude GitHub App
  (github.com/settings/installations → Claude → Configure).

## Next step

L-02..L-06 (foundation), then start agents A-E.

## Session log

- 2026-12-15: Verified Hub, psdraft, plancheck facts (read-only clones). Swift 6.0.3 installed. Docs written (L-01).
