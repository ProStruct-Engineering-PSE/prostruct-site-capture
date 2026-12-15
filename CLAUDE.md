# Working rules for this repo (read before any change)

1. **Read `docs/PROGRESS.md` first. Update it before you finish** (status by task ID, blockers, next step, one
   session-log line). Its first line is always `BUILD STATUS: IN PROGRESS | WAITING FOR DEVICE TEST | BLOCKED | DONE`.
2. **Hard boundary: only change this repo.** Every other repo is READ-ONLY: `psdraft-*`, the Hub backend and
   frontends (`ProStruct-Affiliate-Hub-*`, `ProStruct-CP-Frontend`, ...), `plancheck-ai-*` and any other. No edits,
   branches, commits, issues or PRs there. Never write to their databases, storage buckets or live servers. Our server
   calls Hub only through existing endpoints, read-only. Anything missing becomes a request in `docs/HANDOFF.md`.
3. All our code lives here: `ios/` (app), `server/` (our backend), `contracts/` (schema, API, error codes, log events),
   `shared/` (checklist data), `tools/` (validator), `samples/` (made-up packages), `docs/`.
4. **Owners.** Only the lead changes `contracts/`, `ios/Packages/CaptureKit/Sources/CaptureModels/` and `CLAUDE.md`.
   Build agents own their folders (see `docs/PHASES.md`). Need a contract change? Write it in your report; don't make it.
5. **No secrets, keys or real customer data in the repo.** Samples are fictional and say so. AI calls and keys stay on
   our server. No client names, phones or emails in a package, a log or a test fixture.
6. **Never log** secrets, tokens, transcripts, photos, exact addresses or GPS. Use the fixed event names in
   `contracts/log-events.json` and error codes in `contracts/errors.json`.
7. **Stand-ins:** anything unconfirmed sits behind an interface with a stand-in that is visible in the app and the logs,
   listed in `contracts/standins.json` and `docs/PROGRESS.md`. Release builds fail while one is active.
8. **Never claim** a camera, LiDAR, RoomPlan, offline or background-upload feature works until Talha has tested it on a
   device. Mark it `NEEDS DEVICE TEST`.
9. Tests with every change. Run before committing:
   - `make test` (Swift packages on Linux, server, validator, contract checks)
   - Swift needs a toolchain: `swift` 6.0+ (see README).
10. Git: v1 work on `claude/site-capture-v1`, v2 on `claude/site-capture-v2`. Never push to `main`, never force-push,
    never merge the PR. Commit and push after each finished task, at least every 60 minutes.
11. Write in plain English. Explain structural and Swift terms on first use. Do not invent facts, prices or dates.
