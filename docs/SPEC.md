
# Site visit capture app: spec

## Summary

You will build an iPad Pro app that records a site's existing conditions in one walk. Those records feed AI plan gen in place of hand-drawn as-builts. Today we pay an engineer about $800 per site visit to measure, then draw as-builts by hand. With the app, the engineer pulls the project from ProStruct Design Hub, gets a checklist from Fable of exactly what to capture, walks the site recording video, photos and a LiDAR scan, and uploads. Plan gen reads that package to learn the existing conditions.

Goal: a site visit with no as-built drafting, and a capture complete enough that plan gen never needs a second visit.

## Your role

You own the capture app end to end: build it, test it on real sites, and deliver capture packages that AI plan gen can read.

- iOS app: design, build and ship the iPad app (Swift, native).
- Design Hub and Fable checklist: pull each project from Design Hub and have Fable list what to capture on site.
- Field testing: ride along on site visits, or run them yourself, until engineers can capture without help.
- Upload and storage: packages reach cloud storage complete, with nothing lost when the signal is bad.
- Handoff to plan gen: agree the package format with Utsav and confirm plan gen reads it.
- Feedback loop: track what plan gen gets wrong from each capture, and fix the capture steps or checklist that caused it.
- Works with: me (priorities, sign-off), Utsav (plan gen and what it needs from a site), and the engineers who do site visits (field feedback).

Done means: an engineer captures a real site alone in one visit, plan gen produces existing-conditions sheets from it, and an EOR accepts them without a return visit.

## Site checklist from Design Hub

Before each visit, the app pulls the project from ProStruct Design Hub, and Fable reads it to list exactly what the engineer must capture on site.

- Pick the project: the project list comes from Design Hub.
- Pull the project: the app pulls the files and info: scope of work, address, client notes, existing drawings or permits, client photos, and any plan gen drafts.
- Fable writes the site checklist: Fable reads the project and returns what to capture, where, how (scan, photo, measurement or note) and why plan gen needs it. Example: "Attic over the kitchen: photo of the ceiling joists, size and spacing. Needed for the new beam's load path."
- Required or nice to have: each item is marked. Fable's items add to the standard job-type checklist; they never replace it.
- Download before leaving: the files and checklist go to the iPad before the visit, so they work offline. The engineer can open the project drawings on site.
- Capture against it: each checklist item links to its captures. The review screen blocks finishing while a required item is missing.
- Link back: after upload, the package links to its Design Hub project.

The Fable call runs on a server, never on the iPad. It returns structured JSON with a versioned schema. You own the call; Utsav reviews the prompt and what it asks for.

## Field workflow

1. Before the visit: pick the project, pulled from Design Hub. The app downloads the project files and the Fable site checklist, on top of the standard checklist for the job type (ADU, garage conversion, addition or remodel).
2. Arrive: the app records GPS, date and time. Take a street-front photo and a photo of the address number.
3. Exterior walk: walk the outside with a LiDAR scan running: each wall face, the roofline, yard and setbacks, and the planned work area.
4. Interior, room by room: scan each room, name it from a pick list, and see the walls, doors and windows found.
5. Structure and systems: guided photos of what plan gen can't infer: foundation, attic framing, beam and post sizes, electrical panel and label, water heater, gas meter, visible damage or cracks.
6. Voice notes: hold a button and talk ("joists are 2x8 at 16 inches"). Each note is tied to the room and the active photo or scan.
7. Measurements to confirm: tape-measure 2 or 3 key spans and type them in, to check the LiDAR scale.
8. Review before leaving: the checklist shows each item as done or missing. The engineer can't finish while required items are missing, unless they give a reason ("no attic access").
9. Upload: on site, or later on Wi-Fi, with progress shown until the whole package lands.

## Capture requirements

- LiDAR room scan: walls, doors, windows, openings and ceiling height per room. Floor plan per room, stitched into one plan. Wall lengths within 1 inch, or 2% on long walls.
- LiDAR mesh / point cloud: exterior, attic, crawlspace and odd shapes. Real-world scale, exported as USDZ plus PLY or E57.
- Photos: full resolution (12 MP+), each tagged with room, checklist item, GPS and camera pose in the scan.
- Video: 4K, 30 fps, camera pose logged each frame.
- Voice notes: audio plus automatic transcript, tied to room and time.
- Typed measurements: number plus unit, tied to the scan wall it measures.
- Metadata: project ID, engineer, address, GPS, start and end time, device and app version.

Keep originals (no heavy compression), record every item's position in the shared scan frame, and never mix captures between projects.

## Offline mode

The app works fully offline. An engineer can finish a whole visit with no signal, and the app uploads later by itself.

- Before the visit: the project list, Design Hub files and the Fable checklist download ahead of time and stay cached. A new project can be started on site from an address and linked later.
- Every capture works offline: RoomPlan, LiDAR mesh, photos, video, voice notes, on-device transcription, measurements and checklist review.
- Stays signed in: no connection needed to start or finish a visit.
- Saved as taken: each capture goes to disk immediately and survives a crash or dead battery. Finished visits wait in an upload queue.
- Upload by itself: starts when a connection returns, resumes after interruptions, checks every file. Video waits for Wi-Fi by default.
- Clear status: each visit shows Saved on iPad, Uploading (with percent) or Uploaded.
- Never lose a copy: the iPad keeps a visit until the server confirms every file, and frees space only after that, with the engineer's OK. It warns before storage runs low.

## Output and handoff to AI plan gen

One capture package per visit: a folder with a versioned manifest that plan gen reads with no person in between. Pipeline: Design Hub project and Fable checklist, iPad capture, upload, cloud storage, AI plan gen, draft existing-conditions sheets, India CP, EOR.

Package contents: manifest.json (project, engineer, address, GPS, times, device, checklist status), floorplan.json and floorplan.usdz, scans/, photos/ (with per-photo JSON), video/ (with pose log), notes/ (audio and transcripts), measurements.json.

Plan gen needs: a dimensioned floor plan with ceiling heights, door and window sizes and locations, framing, foundation and roof details where the work is, site context (setbacks, yard, slope, nearby structures), and a list of what was missed and why. You and Utsav agree the schema before the first field test; any change bumps the version.

## Technical approach

Native Swift on Apple frameworks, LiDAR iPad Pro only, offline first.

- Room floor plans: RoomPlan (multi-room capture and merge).
- Everything else in 3D: ARKit scene reconstruction (mesh and scene depth).
- Photos with position: ARKit high-resolution frame capture.
- Video with position: ARKit frames written with AVAssetWriter, so a second camera session doesn't fight ARKit.
- Voice notes: AVAudioRecorder plus the on-device Speech framework.
- Local storage: app container files plus a small local database, resumable after a crash.
- Upload: background URLSession, multipart, pre-signed URLs, checksums.
- Distribution: TestFlight first, then a private App Store app.

Test on the exact iPad model engineers will carry. Plan a spare iPad and battery pack per engineer. Target: a typical 1,500 sq ft house plus yard captured in under 45 minutes.

## Non-goals

- No drawing or CAD in the app; plan gen makes the sheets.
- No AI analysis on the iPad beyond what RoomPlan does.
- No Android, iPhone or web capture.
- No client-facing features.
- No scan editing on site beyond renaming rooms and redoing a scan.

## Acceptance

- Accuracy: on 3 sites with existing as-builts, at least 95% of scanned walls within 1 inch (or 2%).
- Completeness: on 5 real visits, plan gen gets everything it needs with no second visit.
- Checklist catches it: on the 5 pilot jobs, plan gen needs nothing from site that the Fable checklist missed.
- Engineer alone: an engineer who didn't build the app captures a typical house from the checklist alone in under 45 minutes.
- No data loss: force-quit, run the battery down, and capture a full visit in airplane mode. Every capture survives and uploads later.
- Plan gen reads it: 5 packages load by the manifest alone, no hand fixes.
- EOR accepts: existing-conditions sheets from capture packages signed off on at least 3 jobs.
- Cost: cost per visit well under $400 instead of $800 today.
