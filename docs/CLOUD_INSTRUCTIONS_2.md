You are continuing the ProStruct Site Capture project in the GitHub repo talhaf2/prostruct-site-capture.
v1 is code complete on branch claude/site-capture-v1. Its first test on a real iPhone found bugs.
Do ALL remaining work that can be done without other people or a device: Part A (fix v1), then Part B (finish the
loose ends), then Part C (build v2). Work autonomously. Use parallel agents where the work is independent.

START
1. Check out claude/site-capture-v1 and pull. Read CLAUDE.md, docs/PROGRESS.md, docs/PHASES.md, docs/DECISIONS.md,
   docs/PACKAGE_SCHEMA.md, docs/TEST_PLAN.md, docs/HANDOFF.md and docs/RISKS_AND_QUESTIONS.md first.
2. If docs/PROGRESS.md shows some of this work is already done, continue from there. Do not redo it.

RULES
- Change only this repo. Every other repo (psdraft-*, Hub, PlanCheck) is read-only.
- Never push to main. Do not open or merge a pull request.
- Do not email or message anyone. Use the GitHub connector only to read this repo's CI
  results. Create no cloud resources and spend no money.
- No secrets, no real customer data, no real addresses or GPS positions in code, tests, docs or logs. Made-up data only.
- Never claim something works on a device. Mark it NEEDS DEVICE TEST.
- Stand-ins stay clearly labelled, and release builds must still fail while any stand-in is active.
- Unknown value = null plus a reason. Never guess a value.
- Keep the package format agreed with Utsav (0.1 draft). If a fix really needs a format change, make it additive and
  optional, update the schema, validator, samples and docs together, and log it in DECISIONS.md and as a question for
  Utsav.
- Every bug fix starts with a test that fails before the fix. Run all tests before every push.
- Commit and push after each finished item, and update docs/PROGRESS.md each time, so another session can resume.

DEVICE TEST RESULTS SO FAR (iPhone 14 Pro Max, iOS 27.3, demo server)
Worked: install, launch, stand-in banner, demo sign-in, project download, visit start, GPS, full-resolution photo
(8064 x 6048), voice note with transcript, building setup, two RoomPlan room scans, a merged plan, and reopening a
visit after the app was relaunched.
Not tested yet: offline from a cold start, killing the app mid-photo, sealing, upload, background upload, scan accuracy
against a tape, iPad.

================================================================
PART A: FIX THE DEVICE TEST BUGS (branch claude/site-capture-v1)
================================================================

A1. Blank photos and silent voice notes are accepted as done.
  Evidence: while a Mac app was mirroring the phone's screen (UIScreen.isCaptured was true), iOS gave the app black
  video and silent audio. The app saved photos where every pixel was 0 (EXIF exposure 0, ISO 0), and voice notes held
  for about 3 s whose file had 0.02 s of audio at -120 dB. It marked the checklist items done.
  Fix:
  - Photo: check the decoded image before saving. If it is blank, do not save it or complete the item. Say the camera
    gave no picture and offer a retake. Do not reject a real but very dark photo (attic, crawl space): warn and let the
    engineer keep it. Put the check in pure, Linux-testable code with clear thresholds. Cover both photo paths
    (AVCapture and the AR frame during a scan).
  - Voice note: take the duration from the finished audio file, not the recorder clock. If the file is far shorter than
    the hold time, or is digital silence, do not count it. Say so and let the engineer record again.
  - While the screen is being captured or mirrored, show a clear warning on the photo, voice note and room scan screens
    ("Screen mirroring can block the camera and microphone. Stop it before capturing."). Clear it when capture stops.
  - Log each case with new contract event codes.
  Places: ios/App/Capture/PhotoCaptureView.swift (PhotoSaver.save), ios/App/Capture/VoiceNoteButton.swift.

A2. Open spaces become two overlapping rooms, and walls are wrongly marked interior.
  Evidence: an open living/dining space was scanned twice in one session, under two names. Both scans covered the same
  floor area and saw the SAME SIDE of two walls. Cause: FloorPlanMerger sets shared = (pieces come from more than one
  room), and shared always means interior.
  Fix:
  - Use which side of the wall each room is on (wall normal or the room's floor polygon). Only faces seen from OPPOSITE
    sides make a wall shared and interior. Faces seen from the same side are the same face: merge them into one wall,
    and decide the side by the normal single-face rule.
  - Detect when a new room's floor area overlaps an existing room a lot. Ask the engineer: is this the same open space,
    or a redo of that room? Support an open space with more than one use (for example living and dining) without
    duplicate rooms or double-counted area. Prefer a solution with no format change.
  - On the scan screen say: "Open space? Scan it once, as one room."
  - Keep real back-to-back rooms working. Test: same side, opposite sides, partial overlap, small overlap from scan
    noise, redo of a room, and rooms scanned in different sessions.

A3. A partly captured wall gives no clear warning.
  Evidence: furniture blocked one side of the room. Only about 5 ft of a roughly 12 ft side was captured, the room
  outline was not closed, and RM-1 and RM-2 were still marked done. A stub about 1 ft wide and 5.6 ft high in a room
  about 10 ft high was also saved as a wall; it may be furniture.
  Fix:
  - Find gaps in the room outline. Show where each gap is and about how long it is.
  - The engineer must choose: rescan, tape it, mark it as an open side, or give a reason (for example "furniture in the
    way"). RM-1 is not done until each gap is dealt with. Never invent the missing wall.
  - Carry unresolved gaps into the package as a note or null reason that plan gen can see.
  - Flag short, low stubs as "may be furniture. Keep or remove?". Do not remove them silently.

A4. The plan origin can disagree with the origin the engineer described.
  Evidence: Building setup said the origin is the back-right OUTSIDE corner, with x along the front wall. The numbers
  used CaptureState.defaultOrigin: the start of the longest scanned wall's inside face. The package would then describe
  one origin and contain coordinates from another, which would mislead plan gen.
  Fix:
  - Treat the automatic origin as provisional. After the first scan, ask the engineer to pick the matching corner and
    x direction on the plan (the controls exist in RoomScanScreen, "Origin and x direction").
  - If that corner is not in the scan yet (an outside corner, or a room not scanned), store the origin that was really
    used in words, and say plainly that it differs from the planned one.
  - The written origin and the numbers must always match in the package. Block sealing, or require a reason, while they
    do not. Check that the x, y and north directions stay consistent too.

A5. Outdated wall notes.
  Evidence: two walls were saved with side = interior and the old note "Side from the scan: no scanned room on the other
  side. Check."
  Cause: when an existing wall is updated in FloorPlanMerger, the side changes but the automatic note stays.
  Fix: update or remove the automatic note with the side. Never touch a note or side the engineer wrote. Test both.

A6. An empty tape check completes BLD-3.
  Evidence: one tape check with length_ft = null and a reason marked BLD-3 done. BLD-3 needs two or more real overall
  tape dimensions per building. The rule in AutoProgress.changes is right, but the form save passes itemIDs: ["BLD-3"]
  and skips it (VisitViewModel.swift and MeasurementForm saving).
  Fix: BLD-3 is done only by that rule. Show "1 of 2 measured". A check with no length does not count.
  Then audit EVERY form save that passes itemIDs or calls markDone directly, and every AutoProgress rule, for the same
  mistake (for example ARR-2, RM-2, RM-3, FL-1, framing, foundation, utilities). An item must not be done from an empty
  record. If a value is removed later, the item must go back to not done.

A7. The log says "store.recovered_after_crash" on a normal reopen.
  Evidence: the merged floor model (floorplan_first.usdz) is listed as an orphan on every reopen until the floor record
  exists, so a normal reopen looks like a crash. PackageAssembler still includes the file.
  Fix: treat an existing floor model as a known file once that floor has a scanned room. Log recovery only when
  something was really recovered.

A8. Update docs/DEVICE_TEST.md from what we learned:
  - Building setup comes before Rooms. Today the guide leaves it out.
  - Quit Xcode's Device Hub (Cmd+Q), and anything else that mirrors the phone, before testing. Otherwise the camera is
    black and the microphone silent.
  - Scan an open space once. Use a new visit for each test round.
  - Add a SHORT retest list that covers only A1 to A7, then the tests not done yet, in plain English with the exact
    button names. Talha is not a Swift or structural engineer.
  - Add a fast path for the seal and upload test. If closing every required item one by one is slow, add a debug-only
    "close all remaining with a reason" action that cannot exist in a release build.

When Part A is green, push, and write "v1 fixes ready for retest" with the commit hash in docs/PROGRESS.md.

================================================================
PART B: FINISH THE v1 LOOSE ENDS (same branch)
================================================================

B1. Write tools/accuracy/compare.py: compare package values with a small tape/as-built CSV, report each difference and
    the overall error. Standard library only, with tests and a made-up sample.
B2. Fill lastCrashReportAt in Settings.
B3. Add automated tests as close as possible to the device tests still open: cold start with no network, process killed
    at each step of saving a photo, note or scan, a full disk, an upload interrupted and resumed, the server restarting
    mid-upload, an expired sign-in with visits waiting, and a duplicate upload. Fix whatever breaks.
B4. Make each real connection ready behind a setting, with the stand-in still the default. Where an adapter is missing
    or partial, finish it and test it with fakes. Make no live calls: Hub email-code sign-in and project list, Google
    Cloud Storage signed uploads, Fable on AWS Bedrock, Utsav's question export, alert emails. For each, write the exact
    settings needed and one check command in docs/HANDOFF.md.
B5. Make the server deployable: container file, health and readiness checks, start-up that fails clearly when a setting
    is missing, and a short deployment guide. Deploy nothing.
B6. Run a security review of the app and server: sign-in, access to other projects' visits, signed URLs, path handling
    in package files, rate limits, secrets and personal data in logs. Fix what you find.
B7. Review the iPhone and iPad layouts for text that is cut off, small tap targets, and steps that are hard to find.
B8. iOS CI: if the repo is private, macOS minutes are limited. Then run the iOS build only by manual trigger and at the
    end of each Part. Check the repo's visibility first. Do not change it.

================================================================
PART C: BUILD v2 (new branch claude/site-capture-v2, made from the finished v1 branch)
================================================================

Talha has asked for v2 to be built now, without waiting for the v1 retest. Keep it on its own branch so it cannot
disturb v1 testing. If v1 fixes land later, merge them into the v2 branch.
Follow docs/PHASES.md "v2" and docs/SPEC.md:
V-01 ARKit mesh scans for exterior, attic and crawl space, saved as USDZ and PLY. LiDAR range is about 5 m, so guide the
     engineer and show coverage. Property lines stay taped.
V-02 Video with the camera position per frame (AVAssetWriter from ARKit frames). Follow the spec on resolution and
     record what the device really gives. Upload on Wi-Fi only by default. Handle storage space, heat and interruption.
V-03 One shared scan frame for rooms, meshes, photos, video and notes, with positions where known and null plus a reason
     where not.
V-04 Resumable uploads for large files.
Write docs first (schema, architecture, test plan), then code, then tests. v2 fields must be additive, so a v0.1 reader
still works. Add v2 made-up samples and validator checks. Put v2 device tests in a separate section of DEVICE_TEST.md.

================================================================
FINISH
================================================================

Before you stop, have a separate agent review each Part against this prompt and try to break it. Fix what it finds.
CI must be green on both branches. Then end with a short, plain-English message:
1. What is fixed and built, with the commit on each branch.
2. What Talha must test on the phone, in order.
3. What is needed from Aakash, Utsav and Talha.
4. Anything not done, and why.
