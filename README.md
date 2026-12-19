# ProStruct Site Capture

An iPad app that lets one engineer record a house's existing conditions in one visit, offline, guided by a
checklist, and then upload a single **capture package**. Our AI plan generator (psdraft) reads the package and drafts
existing-conditions sheets for the Engineer of Record (EOR).

Status: see the first line of [docs/PROGRESS.md](docs/PROGRESS.md).

## What is here

| Folder | What | Runs on |
|---|---|---|
| `ios/Packages/CaptureKit` | Plain Swift package: data models, visit store, package writer, upload queue logic, floor-plan merge, checklist merge | Linux and Apple (tested on Linux) |
| `ios/App` + `ios/project.yml` | The SwiftUI app (RoomPlan, camera, microphone, screens) | iPad (product), iPhone 14 Pro Max (dev builds only) |
| `server/` | Our small Node/TypeScript backend: sign-in, Hub read-only, checklist + Fable, signed uploads, package finalise, monitoring | Linux |
| `contracts/` | Package JSON schema, API contract, error codes, log events, stand-in list. Lead-owned | - |
| `shared/checklists/` | Standard checklists per job type (DRAFT) | app + server |
| `tools/validator/` | `validate_package.py`, which Utsav runs on any package | Python 3.10+, no extra packages |
| `tools/plangen_export/` | `export.py`: writes a package's walls and facts in the plan generator's conventions. Draft, not agreed yet ([docs/PLANGEN_HANDOFF_PROPOSAL.md](docs/PLANGEN_HANDOFF_PROPOSAL.md)) | Python 3.10+, no extra packages |
| `tools/sheets/` | `make_sheets.py`: draws draft existing-conditions sheets (SVG and PDF) from a package. Draft, not for construction | Python 3.10+, no extra packages |
| `samples/plangen_export/`, `samples/sheets/` | Output of those two tools for the sample packages, checked by `make test-tools` | - |
| `samples/packages/` | Made-up sample packages: a full visit, its correction, a structure-only visit, and a check-existing-drawings visit with drawing pins. **Fictional. Not a real project, house or person.** | - |
| `docs/` | Spec, architecture, phases, schema, hand-off, test plan, risks, decisions, progress | - |

## Quick start (Linux or Mac)

```bash
make test          # all Linux-runnable tests
```

```bash
python3 tools/validator/validate_package.py samples/packages/0000000001/V20261218-K7Q2M9XA
```

The iOS app is compiled on a macOS CI runner (`.github/workflows/ios.yml`). To run it on a phone, see
"Run on your iPhone" in [docs/PROGRESS.md](docs/PROGRESS.md).

## Start here

1. [docs/SPEC.md](docs/SPEC.md): the product spec (unchanged)
2. [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md): how the parts fit
3. [docs/PACKAGE_SCHEMA.md](docs/PACKAGE_SCHEMA.md): what plan gen receives
4. [docs/PHASES.md](docs/PHASES.md) and [docs/PROGRESS.md](docs/PROGRESS.md): what is built, what is next
