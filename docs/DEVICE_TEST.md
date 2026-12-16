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

## C. Walk-through with the demo server (no server needed)

9. Sign-in screen → **Server: Demo server (STAND-IN, made up)** → any email → **Send me a code** → any 6 digits
   except 000000 → **Sign in** (T-02). Expect the home screen with your (made-up) name.
10. **Projects**: three projects marked "(made up)" (T-03). Open **0000000001** → pick the job type → **Download for offline use**. Expect
    "Ready offline".
11. Turn on **Airplane mode**. Close the app fully (swipe it away), open it again. Expect: still signed in, the
    project still opens, drawings open (T-04, T-05).
12. Tap **Start visit** on 0000000001 (job type remodel). Walk the steps on the left:
    - **Arrive**: allow location; take the street-front and address photos (T-06). Expect GPS recorded or a clear
      "no fix" reason.
    - **Rooms**: scan two rooms with RoomPlan, name each from the list (T-07). Expect walls, doors and windows on
      the screen and both rooms in one plan.
    - **Wall types**: measure one wall type at a door opening.
    - **Structure, Site, Utilities, Tape checks**: fill a few forms; use "can't check" with a reason for some.
    - Take photos from a form (T-08) and record a **voice note** with the hold-to-talk button, still in airplane
      mode (T-09). Expect a transcript, or "no transcript" with a reason.
    - **Plan gen questions**: five questions. The "assumed" value must only appear AFTER you answer.
    - **Review and seal**: it must refuse while required items are missing, until you add reasons.
13. **Crash test** (T-11): in the middle of taking a photo, swipe the app away. Reopen: the visit is there, nothing
    you saved is lost.
14. With the demo server nothing is uploaded: the visit stays "Saved on iPad". That is expected.

## D. Upload test with the dev server on your Mac (T-10)

15. On the Mac, in a new Terminal window:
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
16. iPhone on the **same Wi-Fi**, airplane mode off. In the app: Settings → Sign out, then on the sign-in screen
    choose **Dev server** and type `http://<that address>:8080/v1`. Allow "find devices on your local network" when
    asked. Email `dev.engineer@example.invalid`, code `123456`.
17. Start and seal a short visit on project 0000000001. Expect the visit list to show **Uploading %**, then
    **Uploaded**. On the Mac the package appears under `server/.data/bucket/0000000001/<visit id>/` with
    `manifest.json`. Check it:
    ```bash
    python3 tools/validator/validate_package.py server/.data/bucket/0000000001/<visit id> --questions samples/site_questions_SAMPLE_v2.json
    ```
18. **Background upload**: seal another visit, then lock the phone straight away. Wait two minutes, unlock: has it
    uploaded? (NEEDS DEVICE TEST, may need the app open briefly.)
19. **Low battery** (T-12, optional now): let the phone die during a visit, charge, reopen: nothing lost.

## E. What to send back

For each step: OK or what happened. Screenshots of anything odd. If the app crashes, Xcode shows where; copy the red
line. Also try the layout on the iPhone (it's built for iPad first): note any screen that's hard to use.
