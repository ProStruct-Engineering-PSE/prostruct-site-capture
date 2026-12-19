# Device test: run the app on your iPhone 14 Pro Max

For Talha. You need: a Mac with **Xcode 16 or newer**, the iPhone (iOS 17 or newer), a USB cable, and your Apple ID.
Nothing here costs money: a free Apple ID ("Personal Team") is enough for a test install. With a free team the app
stops opening after 7 days; just run it from Xcode again (RISKS R-08).

Every camera, LiDAR, RoomPlan, offline and background-upload feature is **NEEDS DEVICE TEST**: this is the first
time it runs on a real phone. Write down what you see at each step (OK / what went wrong / a screenshot).

## A. One-time setup on the Mac (about 15 minutes)

1. Install Homebrew if you don't have it (https://brew.sh), then XcodeGen (it makes the Xcode project from
   `ios/project.yml`):
   ```bash
   brew install xcodegen
   ```
2. Get the code:
   ```bash
   git clone https://github.com/talhaf2/prostruct-site-capture.git
   ```
   ```bash
   cd prostruct-site-capture && git checkout claude/site-capture-v1
   ```
3. Make and open the Xcode project:
   ```bash
   cd ios && xcodegen generate && open SiteCapture.xcodeproj
   ```
   You should see Xcode open a project named **SiteCapture**.
4. In Xcode: **Xcode → Settings → Accounts → +** and add your Apple ID.
5. Click the blue **SiteCapture** project in the left list → target **SiteCapture** → **Signing & Capabilities**.
   Tick **Automatically manage signing**, choose **Team: (your name) (Personal Team)**. If Xcode says the bundle
   identifier is taken, change it to something unique, e.g. `com.yourname.sitecapture`.
6. Plug in the iPhone, unlock it and tap **Trust** when asked. At the top of Xcode, pick your iPhone as the run
   destination.
7. On the iPhone: **Settings → Privacy & Security → Developer Mode → On** (it restarts). This option only appears
   after Xcode has seen the phone once.

## B. Run it

8. In Xcode press **Run** (▶). The first build takes a few minutes.
   - If the phone says "Untrusted Developer": **Settings → General → VPN & Device Management →** your Apple ID →
     **Trust**, then press Run again.
   - You should see: the app opens with an **orange banner at the top** saying TEST BUILD / stand-ins active
     (T-01). That banner must be on every screen.

## Before every test round (read this first)

- **Quit anything that mirrors or records the phone's screen.** On the Mac: quit Xcode's device window / Device Hub
  (click it, then **Cmd+Q**), QuickTime screen recording, iPhone Mirroring, AirPlay, any screen-sharing app. While
  the screen is mirrored, iOS gives the app a **black camera and a silent microphone**. The app now shows a red bar
  "Screen mirroring can block the camera and microphone. Stop it before capturing." on the photo, voice note and
  room scan screens while that is happening. If you see it, stop the mirroring; the bar goes away by itself.
  (Running the app from Xcode with the cable is fine; only mirroring/recording the screen is the problem.)
- **Start a new visit for each test round** (Projects → 0000000001 → **Start visit**). Old visits keep old data.
- **Order of steps**: Arrive → **Building setup** → Rooms → Wall types → the rest. Building setup comes before
  Rooms: it says which outside corner is the origin and which way x runs.
- **Open spaces**: scan an open living/dining area **once, as one room**. If two scans cover the same floor, the
  app now asks "Same space?" (see R-2 below).

## New step screens (2026-12-17): what the buttons are called now

Older lines in this guide may use the old names. On every step there is now **one card per thing to do**:

| Want to | Do |
|---|---|
| Do it | Tap the card (Photo, Start scan, Set up, Add, Edit ...) |
| Say you can't do it | The card's **...** menu, **Can't do this**, then tap a reason |
| Undo that | The **...** menu, **Undo skip** |
| Skip one value in a form | The **...** next to the value, then tap a reason |
| Record a voice note | The small microphone at the bottom left |
| Go on | **Next: ...** at the bottom |
| Give walls a type | Wall types, **Match walls to a type** |

- **N-1 Forms stay open.** On each step, open the first card, wait 3 seconds, change something, tap **Save**. The form
  must not close by itself, and the card must show what you entered.
- **N-2 Corner picker.** Building setup, **Main house**: tap a corner of the house drawing. x and y are set for you;
  change them under **Name and directions**.
- **N-3 Camera and scan.** Both open from a card and come back to the same step.
- **N-4 Review.** One row per step with how much is left. The number is the same as on the step.

## New scan camera and result screen (2026-12-18, NEEDS DEVICE TEST)

Checked on a simulator with a made-up room only. On the phone (LiDAR), in **Rooms**, **Start scan**:

- **P-1 Camera.** Full screen; white outlines appear on walls; no second set of Apple's hints under ours.
- **P-2 Live outline** (bottom right). Walls appear as you walk, the yellow arrow is you and points the way you look, parts
  not scanned are red and dashed. The phone taps lightly when a wall is found.
- **P-3 Tips.** Move fast: "Move slower". Cover the camera for a moment: "Lost its place...". They go away again.
- **P-4 Flashlight** turns on and off during the scan, and goes off when the scan ends.
- **P-5 Finish early.** It asks "The room isn't complete yet". **Finish anyway** shows the missing part in red.
- **P-6 Result.** Turn and zoom the room; **From above**; the sizes are about right against a tape (nearest inch).
- **P-7 Scan again** replaces the scan: one room on the Rooms step, not two. **Looks good** goes to the next room.

## C. Walk-through with the demo server (no server needed)

9. Sign-in screen → **Server: Demo server (STAND-IN, made up)** → any email → **Continue** → any 6 digits
   except 000000 → **Sign in** (T-02). Expect the home screen with your (made-up) name.
10. **Projects**: three projects marked "(made up)" (T-03). Open **0000000001** → pick the job type → **Download for
    offline use**. Expect "Ready offline".
11. Tap **Start visit** on 0000000001 (job type remodel). Walk the steps on the left, in this order:
    - **Arrive**: allow location; take the street-front and address photos (T-06).
    - **Building setup**: **Add a building**, pick the origin corner and x direction, the north angle (or why not),
      then each floor's level and depth.
    - **Rooms**: tap the **Rooms** step, then under "Scan a room" pick the room in **Room** (e.g. "New: Kitchen")
      and tap **Start scan**. Walk the room, then **Done scanning ...**. For the next room pick it in **Room** and
      tap **Scan next room** (T-07). Answer anything the app lists under "Same space?", "Room outline not closed",
      "May be furniture" and "Origin check".
    - **Wall types**: **Add a wall type**, measured at a door opening.
    - **Structure, Site, Utilities, Tape checks**: fill a few forms; use "can't check" with a reason for some.
    - Photos from a form (T-08) and a **voice note** with the hold-to-talk button (T-09).
    - **Office questions**: the "assumed" value must only appear AFTER you answer.
    - **Review and finish**: it must refuse while required items are missing.
12. With the demo server nothing is uploaded: the visit stays "Saved on iPad". That is expected.

## R. Short retest list for the fixes from the first test (do these first)

Do these in a new visit, with nothing mirroring the screen, in about 20 minutes. Write OK or what happened.

- **R-1 Black photo / silent note (A1).**
  1. Start mirroring the phone on purpose (e.g. open Xcode's device window, or iPhone Mirroring on the Mac). Open
     a photo screen: the red bar must appear. Tap **Take photo**: expect "The camera gave no picture ... It was not
     saved. Retake it." and the checklist item stays open. Hold **Hold to talk** for 3 seconds: expect "The
     microphone recorded nothing. The note was not saved."
  2. Stop the mirroring: the red bar disappears. Take the photo and the note again: both save.
  3. In a dark cupboard, take a photo: expect "This photo is very dark. Keep it, or add light and retake." with
     **Keep dark photo** and **Retake**. Tap **Keep dark photo**: it saves.
- **R-2 Open space (A2).** Scan an open living/dining area as "Living room", then scan the same area again as
  "Dining room". Expect a "Same space?" section. Tap **Same open space: one room (Living room / Dining room)**:
  one room, no double walls. Back-to-back rooms with a wall between them must still share that wall.
- **R-3 Part of a wall missing (A3).** Scan a room where furniture blocks part of one side. Expect "Room outline
  not closed" with about how long the gap is. Tap it and choose **I'll rescan this room**, **Open side: there is no
  wall here**, type a length and tap **Save taped length**, or type a reason ("furniture in the way") and tap
  **Save reason**. "Scan every room" (RM-1) must stay
  open until every gap is answered. A short, low piece (a cabinet side) shows under "May be furniture": **Keep** or
  **Remove**.
- **R-4 Origin (A4).** After the first scan, the "Origin check" section shows what Building setup said. If the
  corner on the plan is that corner, tap **The origin on the plan is the building setup corner**. If not, move the
  origin with the walls listed under "Origin and x direction", or open **That corner isn't in the scan: use the one
  on the plan** and pick how x differs (e.g. **x runs the same way as planned**). Sealing must refuse while this is
  not answered. If you confirmed an outside corner, the building note says the plan's corner is on the inside wall
  faces.
- **R-5 Wall notes (A5).** Scan two rooms that share a wall. Open that wall: its side is interior and it must NOT
  say "no scanned room on the other side". The wall form now has a **Side** control (Exterior / Interior): change
  it on one wall, scan another room, and check your choice stayed.
- **R-6 Tape checks (A6).** Tape checks: **Add a tape check** with "can't check" and a reason: "Two or more overall
  tape dimensions" must stay open and show "Main house: 0 of 2 measured". Add one real length: "1 of 2 measured".
  Add a second: done. Edit one back to "can't check": it goes back to open. Also: a foundation form with only the
  type filled in must not complete the anchor bolt item. **Mark done** on an item with nothing recorded is refused
  with a plain message.
- **R-7 Reopen (A7).** Close the app fully after scanning a room, reopen, open the visit. Nothing is lost. (In the
  Xcode console you should not see "store.recovered_after_crash" for a normal reopen.)

## S. Tests not done yet (after the retest list)

- **S-1 Offline from a cold start (T-04).** Download the project. Turn on **Airplane mode**. Close the app fully,
  open it: still signed in, the project and drawings open, **Start visit** works, take a photo and a note.
- **S-2 Kill mid-photo (T-11).** Tap **Take photo** and immediately swipe the app away. Reopen: the visit opens, every
  earlier photo is there. The next photo gets a new number (a photo saved just before the kill is kept, never
  overwritten).
- **S-3 Seal quickly (fast path, test builds only).** In **Review and finish**, tap **TEST: Close all remaining with
  a reason**. Every open item is closed with "TEST BUILD: closed in bulk ...". Answer the "Origin check" if still
  listed, then **Finish & lock visit** → **Finish & lock**. This button does not exist in a Release build.
- **S-4 Upload (T-10)**: section D below.
- **S-5 Background upload**: step 16 below.
- **S-6 Scan accuracy against a tape.** Pick 5 walls; tape each length and type them as tape checks (or write them
  in a CSV, see `tools/accuracy/README.md`). Send the CSV and the package; we run
  `python3 tools/accuracy/compare.py <package folder> <csv>` (target: within 1 inch, or 2% on long walls).
- **S-7 iPad.** Repeat R-1, R-2, S-1 and S-3 on the iPad when it is available.

## D. Upload test with the dev server on your Mac (T-10)

13. On the Mac, in a new Terminal window:
    ```bash
    cd prostruct-site-capture/server && npm install && cp .env.example .env
    ```
    Find the Mac's Wi-Fi address:
    ```bash
    ipconfig getifaddr en0
    ```
    In `server/.env` set `HOST=0.0.0.0` and `PUBLIC_BASE_URL=http://<that address>:8080`. Then:
    ```bash
    npm run dev
    ```
    Expect: "listening", the active stand-ins, and the dev sign-in code (default 123456).
14. iPhone on the **same Wi-Fi**, airplane mode off. In the app: Settings → Sign out, then on the sign-in screen
    choose **Dev server** and type `http://<that address>:8080/v1`. Allow "find devices on your local network" when
    asked. Email `dev.engineer@example.invalid`, code `123456`.
15. Start and seal a short visit on project 0000000001 (use **TEST: Close all remaining with a reason**, S-3). Expect the visit list to show **Uploading %**, then
    **Uploaded**. On the Mac the package appears under `server/.data/bucket/0000000001/<visit id>/` with
    `manifest.json`. Check it:
    ```bash
    python3 tools/validator/validate_package.py server/.data/bucket/0000000001/<visit id> --questions samples/site_questions_SAMPLE_v2.json
    ```
16. **Background upload**: seal another visit, then lock the phone straight away. Wait two minutes, unlock: has it
    uploaded? (NEEDS DEVICE TEST, may need the app open briefly.)
17. **Low battery** (T-12, optional now): let the phone die during a visit, charge, reopen: nothing lost.

## E. What to send back

For each step: OK or what happened. Screenshots of anything odd. If the app crashes, Xcode shows where; copy the red
line. Also try the layout on the iPhone (it's built for iPad first): note any screen that's hard to use.

## v2 device tests

**Only after the v2 build agents have finished** (see `docs/PROGRESS.md`: the V-B tasks say "written, NEEDS DEVICE
TEST"). Use the branch named there (`claude/site-capture-v2` unless told otherwise) and set it up exactly as in parts A
and B above. These steps test the new 3D scans, video and large-file upload. **Everything here is NEEDS DEVICE TEST:
none of it has ever run on a real iPhone or iPad.** For each step write OK, or what happened, plus a screenshot of
anything odd. Numbers to write down are in **bold**.

You need: the iPhone 14 Pro Max (it has LiDAR) or the iPad Pro, the Mac with the dev server from part D, at least
**5 GB free** on the phone (Settings → General → iPhone Storage), the phone charged above 50 %, and a house you are
allowed to scan (your own is fine). Do not upload scans of a client's house from these tests.

Words used: a **mesh scan** is a 3D surface the phone builds from its LiDAR sensor (the small black circle next to the
cameras), shown as coloured triangles over the camera picture. A **scan frame** (SF-1, SF-2...) is one scan
session's own "zero point"; **placing** a scan means telling the app where that zero point is on the floor plan.

**Names on the new screens (2026-12-18).** The step is now cards, like every other step, and is marked "Optional". Older
lines below use the old names:

| Old name below | Now |
|---|---|
| **Scan exterior** / **Scan attic** / **Scan crawl space** / **Scan other area** | The card **Outside of the house** / **Attic** / **Crawl space** / **Another area**, button **Scan** |
| **Record video** | The card **Video**, button **Record** |
| Row "MESH-1 · Exterior · 6 min" with a **Place in building** button | "Scan 1 · 6 min" inside the card; "Tap to place it in the building" |

### V-T01 Turn the v2 features on

1. Run the app from Xcode (part B). Go to **Settings**. Find the switch **3D scans and video (v2 test)**. It should be
   ON in this test build. Turn it OFF, go back, open a visit: the step **3D scans and video** must NOT be in the
   list on the left. Turn it ON again: the step appears **after "Utilities"**.

### V-T02 Phone without LiDAR (skip if you have none)

2. Only if you have an iPhone or iPad **without** LiDAR: open the step **3D scans and video**. Expect the grey text
   "This iPad can't make 3D scans or video with position (it needs LiDAR)." and no scan buttons.

### V-T03 Exterior mesh scan

3. Start a visit on project 0000000001 (demo server is fine) and do a short **Rooms** scan of one room first (as in
   part C). Then open **3D scans and video** → tap **Scan exterior**. The screen title is "Mesh scan: Exterior".
4. Go outside. Tap **Start scan**. Walk slowly along one wall of the house, about 2 m (6 ft) away, pointing at the
   wall. Expect coloured triangles to cover the wall on screen.
5. Walk back until you are far from the wall (more than 5 m, about 16 ft). Expect the line under the picture to change
   from **"Good distance"** to **"Move closer: LiDAR reaches about 5 m (16 ft)"**. Point at the sky: expect
   **"Point at a wall, floor or roof"**.
6. Look at the small map in the bottom-right corner: green squares where you scanned, orange squares for gaps. Write
   down the text under it (**"Covered: N cells · Holes: M"**).
7. Scan two sides of the house (about 3 to 5 minutes). Note any **"Move slowly"** messages and any heat message.
8. Tap **Stop and save**. A sheet **Place in building** opens. For now tap **Skip (keep without position)**, keep the
   suggested reason, confirm. Back on the step screen expect a row "MESH-1 · Exterior · <minutes>" with "Not placed:
   Could not find reference points" and a **Place in building** button.
9. Tap **Scan other area**, **Start scan**, then **Cancel** → **Discard**. Expect no new row.

### V-T04 Open the scan files on the Mac

10. Seal the visit (add reasons where asked) and upload it to the dev server on your Mac (part D, steps 15-17). On
    the Mac, open the folder `server/.data/bucket/0000000001/<visit id>/meshes/`. Expect three files per scan:
    `MESH-1.json`, `MESH-1.usdz`, `MESH-1.ply`.
11. Double-click `MESH-1.usdz`: it should open in Preview / Quick Look and show the walls you scanned. Write down if
    the size looks right (a door about 2 m / 7 ft high).
12. Check the whole package with the validator (as in step 17 of part D). Expect `VALID`.

### V-T05 Attic or crawl-space scan

13. If you can safely reach an attic or crawl space: **Scan attic** (or **Scan crawl space**), **Start scan**, scan
    for 1-2 minutes with a torch if it is dark, **Stop and save**. Write down: did triangles appear in the dark? Did
    "Move slowly" stay on? Skip this step if it is not safe.

### V-T06 Record video

14. In **3D scans and video** tap **Record video**. Read the line at the top: "Recording at **W x H, N fps** (this
    iPad's best with position tracking)". **Write down exactly what it says.** (The spec asks for 4K at 30 fps; the
    app records what the phone really allows and must never say 4K if it is less.)
15. Tap **Start recording**, walk around a room for about 1 minute, tap **Stop recording**, then **Done**. Expect a
    row "VID-1 · 1 min … · W x H, N fps".
16. Try **Take photo** while recording: it must be greyed out with "Stop recording to take a photo".
17. After uploading (part D), on the Mac open `video/VID-1.mov` in QuickTime: it must play. Open
    `video/VID-1.json` in TextEdit and write down `width_px`, `height_px`, `fps_nominal`, `frame_count`. In Terminal,
    count the pose lines (they should be about equal to `frame_count`):
    ```bash
    wc -l server/.data/bucket/0000000001/<visit id>/video/VID-1.poses.jsonl
    ```

### V-T07 Interruptions during video

18. Start recording. Ask someone to **call your phone**; answer, talk 10 seconds, hang up, go back to the app. Expect
    the message "Recording stopped (a call or another app). What you recorded is saved. Tap "Continue video" to go
    on." Tap **Continue video**: the screen shows **"Part 2"**. Record 20 seconds, **Stop recording**.
19. Start recording again, press the **side button to lock** the phone, wait 10 s, unlock, go back to the app. Expect
    the same kind of message and a saved part.
20. After upload, every `video/VID-*.mov` must play in QuickTime (parts are separate files: VID-2 says "Part 2 of
    VID-1" in the app).

### V-T08 Same-session placement (scan right after a room scan)

21. Do a **Rooms** scan of the room next to the front door. Straight after it, without closing the app, tap **Scan
    exterior**, walk out of the front door and scan the front wall. Stop and save. Expect "Placed: same place as SF-1"
    (or another SF number) on the **Place in building** sheet. If it says "Not placed yet", write that down; it is
    useful information.

### V-T09 Placement with a saved scan (world map)

22. Close the app fully, open it again, continue the visit. Stand in the room you scanned in step 21 and tap **Scan
    other area**. Watch the chip at the top: "Finding earlier scan…" should turn into "Placed: same place as SF-n"
    within about 30 seconds. **Write down how many seconds it took**, or that it never did. Try the same in the attic
    or outside if you can.

### V-T10 Placement with reference points

23. Go back outside to where you made the scan from step 8. On its row tap **Place in building**. The app shows
    "Finding where this scan was… Stand where you scanned." Point the phone at the same wall. **Write down** whether it
    found the place (and how many seconds) or showed "Couldn't find this place in the earlier scan…". Either way, tap
    **Use reference points**.
24. Stand outside near a corner of the house. Follow "Tap a point you can also find on the plan": tap on screen where
    the corner meets the ground. In **Pick the same point on the plan** choose the matching wall end (e.g. "W-1
    start"), choose **At floor level** (or **Typed height** if the ground is lower than the floor: type how much lower,
    as a negative number), tap **Add point**. Do the same at a second corner at least 3 m (10 ft) away.
25. Tap **Check fit**. Write down the text: "Fits within **X in**", or the error message. Tap **Save placement**.
    The row now says "Placed in building".

### V-T11 A photo's position

26. During a mesh scan, tap **Take photo** near a known spot (e.g. standing in a doorway). After upload, open that
    photo's `.json` file under `photos/` on the Mac and copy the `position` part into your notes. Compare with the
    floor plan: is the doorway roughly at those `x_ft`, `y_ft` numbers? (A rough check is enough.)

### V-T12 Heat (and optionally low space)

27. Scan the exterior continuously for 10-15 minutes on a warm day, or with the phone in the sun. Note when (minutes)
    **"iPad is getting hot"** appears. If the phone gets very hot, the app must stop by itself with "The iPad is too
    hot, so recording stopped. What you captured is saved. …" and the scan must appear as a row. Let the phone cool
    down. Do not try to overheat it on purpose beyond this.
28. Optional, only if you have a spare phone you can fill up: with less than 2.5 GB free, **Start recording** must be
    refused; while recording, when free space drops under 1.5 GB, it must stop and save by itself.

### V-T13 Force-quit during video

29. Start recording, walk for 30 seconds, then swipe the app away (force-quit) **while it is still recording**.
    Open the app again and continue the visit. Expect the video to be listed (a row with VID-n). After upload it must
    play in QuickTime (possibly a second or two shorter than what you filmed).

### V-T14 Large-file upload, Wi-Fi drop and the cellular rule

30. With a visit containing a video of at least 2 minutes, seal it while on **cellular only** (Wi-Fi off). Expect the
    visit status "Uploading …% · video waits for Wi-Fi" and the photos/JSON still uploading.
31. Tap **Upload video on cellular**. Expect the dialog "Send … of video over cellular? This may use your data plan."
    Tap **Wait for Wi-Fi** (nothing changes). Then turn Wi-Fi on (same network as the Mac).
32. While the percentage is rising, turn **Wi-Fi off** for 30 seconds, then on again. Expect the percentage to carry
    on from about where it was (not from 0). Write down the percentage before and after.
33. Lock the phone during the upload for 2 minutes, unlock: did it continue? (background upload, may need the app
    open briefly).
34. At the end expect **Uploaded**, and the validator (part D step 17) says `VALID` for that visit.

### What to send back (v2)

For each V-T step: OK or what happened, plus the written-down values: the video format line (step 14),
`width_px`/`height_px`/`fps_nominal`/`frame_count` and the pose line count (step 17), relocalisation time (step 22),
the fit text (step 25), when the heat message appeared (step 27), upload percentages before/after the Wi-Fi drop (step
32). Screenshots of anything odd. If the app crashes, copy the red line from Xcode.
## Low-storage warnings (added 2026-12-17, NEEDS DEVICE TEST)

Optional, only if you can safely fill the phone (e.g. a large video you then delete). Free space is what
**Settings → General → iPhone Storage** shows.

- **L-1:** with less than 3 GB free, tap **Start visit**. Expect a "Low storage" message saying how many photos fit,
  with **Start anyway** and **Cancel**.
- **L-2:** with less than 1 GB free, open a visit. Expect an orange warning under the visit header.
- **L-3:** with less than 300 MB free: the warning turns red; **Take photo** and **Scan a room** show "Not enough
  space" and don't open the camera; a voice note and typed values still save, and the visit can be sealed.

## Easier screens and ProStruct look (added 2026-12-17, NEEDS DEVICE TEST)

The app now uses the ProStruct green and logo, and many screens changed. Nothing below has run on a phone yet.

- **U-1 Look:** the app icon is the ProStruct house mark; sign-in shows the ProStruct wordmark. Switch the phone to
  dark mode (Settings → Display & Brightness): text on green buttons must still be easy to read.
- **U-2 Start:** a new visit already has **Main house**. The GPS status fills in by itself when the visit opens (no
  button). In a basement or with Location off, expect **Try again** and **Save without GPS**.
- **U-3 Next step:** each step ends with a green **Next: …** button and "Step n of 10". Walk the whole visit with it.
- **U-4 Photos:** **Take photo** keeps the camera open: take 3 photos in a row; each shows "Saved – Photo N" and a
  thumbnail; **Done** closes. With camera access turned off for the app, expect **Open Settings**.
- **U-5 Voice note:** tap once to start (red, with a timer), tap again to save. Holding and releasing also works.
  Play a saved note back from **Photos and notes**.
- **U-6 Delete by mistake:** swipe left on a record in a list → **Delete** asks first. Delete a photo from **Photos and
  notes**: it says where the photo is used. A wall from a scan can't be deleted and says why.
- **U-7 Forms:** type a length and tap **Save** straight away, without closing the keyboard: the value must be kept.
  Swipe a form down after typing: it must not close; **Cancel** asks "Discard changes?". The keyboard has **Done** and
  the ' " ½ ¼ ¾ keys on length fields.
- **U-8 Room scan:** after a scan, the room-name chooser offers names not used yet. The building corner text uses
  wall names (e.g. "Kitchen – north wall"), not codes like W-2.
- **U-9 Review:** **Still to do** is at the top; tapping a line opens its step.
- **U-10 Offline and upload:** in airplane mode a line "Offline · you can keep working…" shows at the top. Finish a
  visit: it says "Locked – …" with the reason it is waiting, and **Upload now** works when back online.
- **U-11 v2 only:** on the 3D scan screen the map says "N gaps to fill" in words (no point or cell counts).

## Automatic project download and newer drawings (C-02b)

- [ ] On Wi-Fi, sign in: projects with a job type show "Getting your projects ready…", then "Ready offline", without a tap.
- [ ] Turn Wi-Fi off (mobile data on), have the office upload a new drawing to a downloaded project, pull the list down:
      the project shows "Update available: 1 new drawing" in orange; nothing downloads.
- [ ] Turn Wi-Fi back on: the project updates by itself; opening it shows "Drawings updated <date>" once.
- [ ] Settings → turn off "Download my projects on Wi-Fi": nothing downloads by itself any more.
- [ ] Start a visit, then update the project's drawings in Hub and let the app update them (end the visit first, or
      on another device): reopening the visit shows "Drawings changed in Design Hub after this visit started".
- [ ] Project list → **Download all**: every active project downloads (on mobile data it asks first); the message says
      what happened; finished projects are listed last with "Finished" and are not downloaded.

## Face ID lock

- [ ] Settings → **Lock with Face ID** on: Face ID is asked once to turn it on.
- [ ] Close the app fully and open it: "Site Capture is locked" and Face ID straight away; cancel Face ID → the
      passcode works.
- [ ] Go home for 30 seconds and back: not locked. For over a minute: locked.
- [ ] App switcher: the Site Capture card shows the lock cover, not a project or photo.
- [ ] During a visit, take photos and scan a room: never locks.
- [ ] Start an upload, lock, wait: the upload finishes while locked.

