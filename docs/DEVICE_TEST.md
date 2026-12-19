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

## Round 3 checklist additions (added 2026-12-18, NEEDS DEVICE TEST)

New values in the forms. None of this has been run on a device yet. In every form, a value you can't check is closed
with the **...** next to it and a reason, or with **Can't check the rest** at the bottom. Use a **Remodel** project
for N3-1 to N3-8 and a **Garage conversion** project for N3-9.

**Which build:** every round 3 section of this guide (this one, "Visit type", "Check drawings", "Framing on the
plan") needs the app built from the branch `claude/site-capture-round3`, not `claude/site-capture-v1`: in step A use
`git checkout claude/site-capture-round3`. For the upload steps use the dev server on the Mac (section D) started
from that same checkout. A server running the v1 branch does not know `visit_mode` and refuses a round 3 visit when
it is finalized.

- **N3-1 Outside wall finish.** Building setup, tap **Main house**. Under North angle there is **Outside wall
  finish**: pick **Stucco**, **Other brittle (brick veneer, stone)** or **Flexible (siding, panel)**, tap **Save**.
  Tap **Save** without picking one: the form stays open and marks the field in red. Then tap the **...** next to it,
  **Mixed finishes, no main one**, **Save**: it saves.
- **N3-2 Plate height.** Building setup, tap **First floor**. Type **Plate height** (for example 8' 1"), **Save**.
  The Building setup step must show nothing left for that floor. Open a floor saved before this build: its card says
  **Still needed: plate height**.
- **N3-3 Stud spacing.** Wall types, **Measure a wall** (or open a wall type). Under **Studs (if visible)** tap
  **Fill the usual stud spacing**, pick **16"** or **24"**; the **Stud spacing** field shows it. Type another number
  (19.2) and **Save**. Then try the **...** next to it, **Studs not visible (wall finished on both sides)**.
- **N3-4 Foundation.** Structure, **Foundation**. Pick **Type** = **Crawl space**. Check these fields exist and save:
  **Footing bars** (None / 1 #4 top and bottom / 2 #4 top and bottom), **Concrete strength** (starts as "Can't
  check: No record of the concrete strength on site"), **Cripple wall height (0 if none)**, **Outside ground above
  the crawl space**, **Sill plate species (from the stamp)** (DF-L / Hem-Fir / Other; the **...** offers **No grade
  stamp visible**). Take a photo of the stamp with **Take photo** in the same form.
- **N3-5 Concrete strength needs its record.** In the same form tap **Undo** on Concrete strength, type **2500**,
  tap **Save**: it must refuse and ask for the record. Type the record in **Which record (e.g. 1988 drawings, sheet
  S1)**, **Save**: it saves.
- **N3-6 Slab on grade.** New foundation, **Type** = **Slab on grade**: **Cripple wall height** and **Outside ground
  above the crawl space** must already read "Can't check" with "Slab on grade: no crawl space".
- **N3-7 Chimney and roofing.** Structure, **Chimney**: new sections **Where it is and what it does** (**Position**,
  **Storeys it passes**, **Pick what it serves**, **What it serves**, **Does the work touch it?**) and **Steel and
  footing** (**Reinforced (steel bars inside)?**, **Anchored to the roof or floors?**, **Footing width**, **Footing
  length**, **Footing depth**). Fill some, tap **Can't check the rest**, pick a reason, **Save**. Material now offers
  **Concrete**. Structure, **Roofing**: **Roof sheathing** offers Plywood, OSB, Solid boards, Skip boards (gaps
  between); "Can't tell" is gone, use the **...** and **Can't see the roof sheathing**.
- **N3-8 Under a new post (remodel only).** Structure has a card **Under a new post**. Tap it: type **Where**,
  pick **Wall being removed**, pick **What is under it** = **Girder** and **Save** (no footing fields shown). Add
  another with **Footing**: **Footing width**, **Footing length**, **Footing depth** appear. The card lists both, and
  the item is done. On a job with no new post: the card's **...**, **Can't do this**, **Not present**.
- **N3-9 Garage conversion only.** Structure, **Foundation**: the field **Moisture barrier visible under the slab?**
  (Yes / No; the **...** offers **Can't tell: slab edge not exposed**) is there, and is NOT there on a remodel.
  Structure also has a card **Attic clear height**: it opens the floor form, where **Attic clear height** is now
  shown; type it, **Save**, the card shows the height.
- **N3-10 Review.** On **Review and finish**, each of the above that is still open is counted under its step, and
  finishing is blocked until it has a value or a reason.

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

## Visit type: Everything / Structure only / Check existing drawings (round 3, NEEDS DEVICE TEST)

Not run on a device yet. The demo project `0000000001` is a remodel, so it suggests **Everything**.

- [ ] Open a project. Under **Job type** there is a section **Visit type** with three rows, each with one help line:
      **Everything**, **Structure only**, **Check existing drawings**. One row is marked "(suggested)" and is selected.
      The help lines read: "Foundation, framing, roof and damage. Optional: room scans, wall types, floor levels, site
      plan, utilities and tape checks." and "Drawings exist: check them on site with pins. Optional: room scans, wall
      types and tape checks."
- [ ] Change **Job type** to ADU: "(suggested)" moves to **Structure only**. To Remodel: back to **Everything**.
- [ ] Tap **Structure only**, then **Start visit**. The step list shows 6 steps (Arrive, Building setup, Structure,
      Site, Office questions, Review and finish), then a header **Optional for this visit** with Rooms, Wall types,
      Utilities and Tape checks. The top says "0 of 6 steps done" (or 1 of 6 when there are no office questions).
- [ ] The row **Visit type** under the address shows "Structure only".
- [ ] Open **Building setup**: the title says "Step 2 of 6". Open the floor card, fill in only **Plate height** and
      the roof slope, leave level, ceiling height and floor depth empty, and save: it saves without complaining.
      **Next: Structure** skips Rooms.
- [ ] Open **Site**: Work area photos is needed; Ground slope, Property lines, Nearby structures and Yard photos sit
      under **Optional for this visit**.
- [ ] With no room scanned, open **Property lines** on Site: under **Taped from wall** a line says there is no wall
      to pick and it is saved without one. Type a distance, pick how you know the line, save: it saves. (On an ADU
      job this is how the two ADU distance cards get done without a scan.)
- [ ] Open **Rooms** (under the optional header): the title says "Optional step", and on the right of **Rooms** it
      says **Optional** in grey (never a green "Done" while nothing is scanned). Scanning still works.
- [ ] Do the needed cards without scanning any room (skip what you can't do with ⋯ → **Can't do this**). Open
      **Review and finish**: nothing asks for a room scan, wall types, utilities or tape checks. One line reads
      "Not needed for this visit: N items". **Finish & lock visit** works.
- [ ] Take one yard photo before finishing: the "Not needed" count goes down by one.
- [ ] Tap the **Visit type** row → sheet **Visit type** → tap **Everything**. A question asks first: "Change to
      Everything?" with a line like "12 more items needed. Nothing you recorded is deleted." and the buttons
      **Change** and **Cancel**. Tap **Cancel**: nothing changes. Tap **Everything** again → **Change**: the sheet
      closes, the step list shows all 10 steps again, nothing you recorded is gone. Change back to **Structure only**
      the same way (the line then says how many items become optional).
- [ ] In the sheet tap the type the visit already has: the sheet just closes, no question.
- [ ] After **Finish & lock visit** the **Visit type** row is greyed out.
- [ ] Visits → **+** (start from an address): the same **Visit type** section is there.
- [ ] Upload the visit to the dev server (section D), then on the Mac:
      `python3 tools/validator/validate_package.py <the stored package folder>` prints VALID, and `manifest.json` has
      `"visit_mode": "structure_only"`.

## Check drawings: pins on a downloaded drawing (round 3, NEEDS DEVICE TEST)

Not run on a device yet. The screens (`ios/App/Screens/DrawingPinViews.swift`) are compiled by the `ios-build` workflow on
the macOS runners, and the screenshot tour shows them in the simulator; that is all.
You need a project with at least one downloaded drawing: a PDF with two or more pages, and if you can an image (JPEG
or PNG) and a PDF whose page is rotated (a landscape sheet stored sideways).

- [ ] Open the project, pick **Check existing drawings** under **Visit type**, tap **Start visit**. The step list
      shows 8 steps; the third is **Check drawings**. Its title says "Step 3 of 8".
- [ ] **Check drawings** shows one card per downloaded drawing, each with **Open drawing** and "No pins yet".
- [ ] Tap **Open drawing**. The drawing fills the screen. Pinch to zoom and scroll: it behaves like the drawing
      viewer on the project screen.
- [ ] Tap **Add pin**. A bar at the top reads "Tap the place on the drawing." Tap a clear spot, for example the corner
      of a room. A sheet **New pin** opens.
- [ ] In the sheet the item list offers only things a drawing can show (sizes, types, distances). **Location and
      time**, photo items (house front, utilities, work area photos) and room scans are not in the list.
- [ ] In the sheet: type in **Search** (for example "joist"), tap **Floor joists**. Three big rows appear: **As
      drawn**, **Different**, **Can't verify**. Tap **As drawn**. Tap **Take photo**, take one, come back. Tap **Save**.
- [ ] A round green marker "1" (about a fingertip wide, the number in the phone's plain font) sits **exactly where you
      tapped**. Zoom in and out and scroll: it stays on that spot of the drawing and keeps the same size on screen.
- [ ] Scroll to page 2 (or later), **Add pin**, tap there, pick another item, **Can't verify**, pick a reason, do not
      take a photo: pick one of the "no photo" reasons. **Save**. Marker "2" is on page 2 where you tapped.
- [ ] Zoom far in, **Add pin**, tap: the marker is under your finger (not shifted).
- [ ] **Add pin**, then tap the grey area beside the page: no sheet opens; the bar reads "That tap was outside the
      page. Tap on the drawing." Tap **Cancel** in the bar.
- [ ] Rotated PDF page (if you have one): **Add pin**, tap near the top-left corner of the page as you see it. The
      marker is where you tapped. (This is the case most likely to be wrong: say exactly where it landed.)
- [ ] An image drawing (if you have one): the same test. The marker is where you tapped.
- [ ] **Different**: **Add pin**, tap, pick **Anchor bolts**, tap **Different**, tap **Enter what you found**. The
      usual Foundation form opens on top. Fill it in and **Save**: you are back in the pin sheet and it reads
      "Saved: ...". Take a photo, **Save**.
- [ ] Tap **Add pin**, tap, pick **Note only (no checklist item)**, type a note, photo, **Save**.
- [ ] Tap just beside marker "1" (a finger's width away, not on it): the sheet **Pin 1** opens with what you entered.
      Do this zoomed out and zoomed in. Tap **Cancel** without changing anything: it closes at once.
- [ ] Open **Pin 1** again, type a reason or a note, tap **Cancel**: a question "Discard this pin?" offers **Discard
      changes** and **Keep editing**. **Keep editing** keeps what you typed.
- [ ] In **Pin 1** tap a photo thumbnail: the photo opens full size; close it: the pin sheet is still open with
      everything you typed.
- [ ] Tap marker "1": the sheet **Pin 1** opens with what you entered. Change **As drawn** to **Can't verify**, give a
      reason, **Save**. The **Pins** button (top right) lists every pin by name; tapping one opens it too.
- [ ] Tap **Done**. The drawing's card now reads "4 pins" (or however many). Open **Structure**: the Floor joists card
      reads "Closed by pin 1"; the Foundation card shows the record you saved. Nothing is listed twice.
- [ ] On the Floor joists card, the ⋯ menu does not offer **Undo skip**.
- [ ] **Open drawing** again, tap marker "1", **Delete pin**, **Delete**. Back on **Structure** the Floor joists card
      is open again ("Add").
- [ ] Add a new pin: its number is one higher than the highest so far (a deleted number is not used again).
- [ ] Kill the app (swipe it away) with the drawing open and pins saved. Open the app and the visit again: every pin
      is still there, on its place, and the cards still read "Closed by pin n".
- [ ] **Review and finish**: the line under the ring reads like "5 done · 2 skipped · 1 closed by a pin".
- [ ] A project with no downloaded drawing (start without downloading): **Check drawings** shows one line, "No
      downloaded drawings for this project. Record everything with the other steps.", and the visit can still be
      finished.
- [ ] Finish and upload to the dev server (section D), then on the Mac:
      `python3 tools/validator/validate_package.py <the stored package folder>` prints VALID, and the folder has
      `drawing_pins.json`. Open it: `x_frac` and `y_frac` of pin 1 match where it sits on the page (0.5, 0.5 = middle).

## Framing on the plan (round 3 Part D1, NEEDS DEVICE TEST)

Not run on a device. The screen (`ios/App/Screens/FramingPlanScreen.swift`) is compiled by the `ios-build` workflow on
the macOS runners and photographed by the screenshot tour in the simulator; that is all.
The arithmetic behind it (where a touch is on the plan, directions, outlines) is tested on Linux; whether a finger
really lands where it should can only be seen on a phone.

Words: a **joist** is the horizontal framing under a floor; a **beam**, **girder** or **header** is one larger
member; a **post** is a vertical one; a **bearing wall** carries load from above.

Scanned floor (visit type **Everything**, at least one room scanned, at least one floor joist, one beam or header
and one post recorded on **Structure**):

- [ ] Open **Structure**. Under **Framing** there is a card **Framing on the plan** with "0 of N placed" and a button
      **Open**. It is not counted in "N left".
- [ ] Tap it: a full-screen plan opens, titled **Framing on the plan**, with a floor picker (if the building has two
      floors), the hint "Tap a room, a wall or a spot. Drag to draw a beam or an area.", zoom buttons, and a list
      **Not placed yet (N)**.
- [ ] Tap inside a scanned room: a sheet **What is here?** opens with sections "Joists in <room name>",
      "Ceiling joists in ...", "Rafters in ...", "Post here" and **Start a line here**. Tap the joist you recorded:
      the room fills with a dashed outline, a label like `2x8 @ 16"` and a two-headed arrow. A sheet **On the plan**
      opens next.
- [ ] In **On the plan** tap **Up and down on the plan  ↕**: the arrow now points up and down the screen. Tap
      **Left to right on the plan  ↔**: left and right. **Check against the real joists**: stand in the room, hold the phone so the plan matches the room, and
      confirm the arrow runs the way the joists really run. Do this again in a room where the building's x direction
      is NOT across the phone (the plan is never rotated on screen).
- [ ] Tap **Tap two points on the plan**, then tap two points along a joist. A bar shows what it read, for example
      "Left to right on the plan (you drew 3° off; within 5° counts as left to right)" with **Save**, **Keep 3°
      exactly** and **Cancel**. A diagonal reads like "At an angle: 30° up from left to right". **Save**.
      Then open **Structure**, the joist's own form: **Which way it runs** shows the same direction (it is stored
      there, once).
- [ ] Drag across a doorway or along a wall: **What did you draw?** offers Beam, Girder, Header along the line and
      Joists / Ceiling joists / Rafters across the dragged area. Pick your header: a thick line with `4x10 header`.
- [ ] **Touch accuracy:** tap exactly on a room corner to place a post ("Post here"). The square must sit under
      where your finger was. Repeat after **Zoom in** (150%, 200%, 300%) and after scrolling the zoomed plan.
- [ ] Zoomed in, a drag moves the plan instead of drawing. Tap a spot → **Start a line here** → tap the other end:
      the same **What did you draw?** sheet opens.
- [ ] Tap close to a wall you saw carrying joists: the sheet shows **Bearing wall** with the button
      **Confirmed bearing on site: <wall name>**. Tap it: the wall is drawn thick. Open **Structure → Bearing
      walls → Pick walls**: that wall says "bearing". Change it there to not confirmed: back on the plan it is gone.
- [ ] In **Not placed yet** tap a member → **Position unknown** → tap "Can't tell where it bears": it moves to
      **On this floor** with "Position unknown: Can't tell where it bears".
- [ ] **New floor joist** in the "What is here?" sheet opens the usual joist form; after **Save** the new joist is placed
      where you tapped. **Cancel** in the form places nothing.
- [ ] Tap a placed run on the plan → "Here already" → **Remove from the plan**: it is gone from the plan and back in
      **Not placed yet**; the member is still on the Structure step.
- [ ] Scan the room again so a wall moves: the plan still shows the old outline, in the warning colour, and
      **Review and finish** shows "Framing to check, the plan changed since it was placed: N". Open the area placed in
      the room → **Use the room's outline as it is now**.
- [ ] After that rescan, every post, beam and dragged area on that floor is listed too, with "This floor was scanned
      again or re-aligned after this was placed. Check it." Nothing has moved. Open each → **Keep it where it is**
      (or move it, or **Remove from the plan**). The Structure card reads "N to check: the plan changed" until done.
- [ ] Tap **Mark all N "Not placed on the plan"**: the card on Structure reads "1 of 5 placed, 4 marked not placed"
      (not "5 of 5 placed").
- [ ] **Review and finish** shows one grey line "Framing not placed on the plan: N (...)" while members are left, and
      **Finish & lock visit** still works with it there.
- [ ] The room scan screen's **Plan** preview shows the placed framing too.

Sketch (visit type **Structure only**, no room scanned):

- [ ] **Framing on the plan** opens a grid with the line "Sketch, not to scale. 1 square = 1 ft. ...".
- [ ] Drag a rectangle → **New sketch room** → type "Kitchen" → **Add room**: the rectangle appears with its name.
- [ ] Tap inside it → pick the joist; drag a line → pick the header; tap → **Post here**; drag a line → **Confirmed
      bearing on site: draw it along this line**.
- [ ] Finish the visit, upload to the dev server (section D), then on the Mac:
      `python3 tools/validator/validate_package.py <the stored package folder>` prints VALID and
      `framing_plan.json` has `"frame": "sketch"` and `"method": "estimated"` on every placed run.
- [ ] In a visit where the first floor IS scanned, the first floor shows the scanned plan, never the grid.
- [ ] Sketch a floor, then scan a room on that floor: **Review and finish** says the floor was scanned after framing
      was sketched on it; on the plan screen **Remove the sketch** clears it and finishing works again.

Send back: a screenshot of the plan with one of each (area with arrow, line, post, bearing wall), and say for the
post test how far off the square was at each zoom.

## Face ID lock

- [ ] Settings → **Lock with Face ID** on: Face ID is asked once to turn it on.
- [ ] Close the app fully and open it: "Site Capture is locked" and Face ID straight away; cancel Face ID → the
      passcode works.
- [ ] Go home for 30 seconds and back: not locked. For over a minute: locked.
- [ ] App switcher: the Site Capture card shows the lock cover, not a project or photo.
- [ ] During a visit, take photos and scan a room: never locks.
- [ ] Start an upload, lock, wait: the upload finishes while locked.

