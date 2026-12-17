import XCTest

/// The recorded demo: uses the app on the simulator, paced to the narration (tools/demo/narration.json), while
/// `.github/workflows/demo-video.yml` records the screen. Made-up demo projects, clean look (`-screenshotMode`).
///
/// For each part ("cue") it notes the clock time, does that part's taps, and waits until the narration for it has
/// finished. The times go to $DEMO_TIMELINE so the voice can be laid over the recording at the right moments.
/// Like the screenshot tour it never fails: a control that can't be found is skipped and the demo goes on.
final class DemoTour: XCTestCase {
    private var app: XCUIApplication!
    private var seconds: [String: Double] = [:]
    private var timeline: [[String: Any]] = []
    private var cueStart = Date()
    private var cueLength = 0.0
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    override func setUp() {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchArguments = ["-screenshotMode"]
        let env = ProcessInfo.processInfo.environment
        if let path = env["DEMO_CUES"], let data = FileManager.default.contents(atPath: path),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let cues = json["cues"] as? [[String: Any]] {
            for c in cues { if let id = c["id"] as? String, let s = c["seconds"] as? Double { seconds[id] = s } }
        }
        addUIInterruptionMonitor(withDescription: "System alerts") { alert in
            for label in ["Allow While Using App", "Allow Once", "Allow", "OK"] where alert.buttons[label].exists {
                alert.buttons[label].tap(); return true
            }
            return false
        }
    }

    override func tearDown() { saveTimeline() }

    func testDemo() {
        app.launch()
        let email = app.textFields["name@company.com"]
        _ = email.waitForExistence(timeout: 20)
        sleep(2)

        // Sign in.
        cue("c01_intro")
        pause(3.5)
        if email.exists { email.tap(); email.typeText("engineer@example.com") }
        endCue()

        cue("c02_code")
        tap(app.buttons["Send me a code"], wait: 2)
        let code = app.textFields["Code from the email"]
        if code.waitForExistence(timeout: 10) {
            pause(1.5)
            code.tap()
            code.typeText("12345")
            pause(1.0)
            code.typeText("6")  // the sixth digit signs in by itself
        }
        endCue()
        if code.exists { tap(app.buttons["Sign in"].firstMatch, wait: 2) }

        // Projects.
        cue("c03_projects")
        endCue()

        cue("c04_project")
        pause(1.5)
        let project = app.staticTexts.matching(NSPredicate(format: "label CONTAINS '100 Example Street'")).firstMatch
        if !tap(project, wait: 5) { tap(app.cells.element(boundBy: 0), wait: 3) }
        endCue()

        cue("c05_download")
        pause(4.0)
        tap(app.buttons["Download for offline use"], wait: 3)
        pause(3.0)
        app.swipeUp(velocity: .slow)
        endCue()

        cue("c06_start")
        pause(2.5)
        let start = app.buttons["Start visit"]
        if find(start) { start.tap() }
        tap(app.buttons["Start anyway"], wait: 2)
        endCue()

        // The ten steps.
        cue("c07_arrive")
        pause(5.0)
        app.swipeUp(velocity: .slow)
        endCue()

        cue("c08_voice")
        pause(3.0)
        app.swipeDown(velocity: .slow)
        endCue()

        step("c09_building", "Building setup")
        step("c10_rooms", "Rooms")

        next("Wall types")
        cue("c11_walls")
        pause(3.5)
        let add = app.buttons["Add a wall type"]
        let formOpen = find(add) && tap(add, wait: 1)
        endCue()
        if formOpen {
            tap(app.buttons["Cancel"], wait: 2)
            tap(app.buttons["Discard changes"], wait: 1)
            pause(0.5)
        }

        step("c12_structure", "Structure")
        step("c13_site", "Site")
        step("c14_utilities", "Utilities")
        step("c15_tape", "Tape checks")
        step("c16_questions", "Office questions")
        step("c17_review", "Review and finish")

        // Back out of the visit to the Visits tab.
        closeVisit()
        cue("c18_upload")
        pause(1.0)
        if !tap(app.tabBars.buttons["Visits"], wait: 4) { tap(app.buttons["Visits"], wait: 2) }
        endCue()

        cue("c19_end")
        endCue()
        pause(1.5)
    }

    // MARK: pacing

    /// Start of one narrated part: note the time.
    private func cue(_ id: String) {
        cueStart = Date()
        cueLength = seconds[id] ?? 8
        timeline.append(["id": id, "t": cueStart.timeIntervalSince1970])
        saveTimeline()
    }

    /// Wait until this part's narration is over (plus a short breath).
    private func endCue() {
        let left = cueLength + 0.3 - Date().timeIntervalSince(cueStart)
        if left > 0 { Thread.sleep(forTimeInterval: left) }
    }

    private func pause(_ s: Double) { Thread.sleep(forTimeInterval: s) }

    private func saveTimeline() {
        guard let path = ProcessInfo.processInfo.environment["DEMO_TIMELINE"], !path.isEmpty,
              let data = try? JSONSerialization.data(withJSONObject: ["device": isPad ? "ipad" : "iphone", "cues": timeline])
        else { return }
        try? data.write(to: URL(fileURLWithPath: path))
    }

    // MARK: moves

    /// One step of the visit: go to it with the Next button, then scroll slowly while its narration plays.
    private func step(_ id: String, _ title: String) {
        next(title)
        cue(id)
        pause(min(4.0, cueLength * 0.4))
        app.swipeUp(velocity: .slow)
        if cueLength > 9 { pause(2.5); app.swipeUp(velocity: .slow) }
        endCue()
    }

    /// Tap "Next: <title> →" at the bottom of the current step (scrolling down to it), or the step's row in the list.
    private func next(_ title: String) {
        let button = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Next: \(title)")).firstMatch
        if find(button) { button.tap(); pause(0.6); return }
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
        if find(row) { row.tap(); pause(0.6) }
    }

    /// Scroll until the control is on screen (lists only create the rows that are visible).
    private func find(_ e: XCUIElement) -> Bool {
        if e.waitForExistence(timeout: 0.6), e.isHittable { return true }
        for _ in 0..<7 {
            app.swipeUp()
            if e.exists, e.isHittable { return true }
        }
        for _ in 0..<7 {
            app.swipeDown()
            if e.exists, e.isHittable { return true }
        }
        return false
    }

    @discardableResult
    private func tap(_ e: XCUIElement, wait: TimeInterval) -> Bool {
        guard e.waitForExistence(timeout: wait) else { return false }
        if e.isHittable { e.tap(); return true }
        let f = e.frame
        guard !f.isEmpty, app.frame.contains(CGPoint(x: f.midX, y: f.midY)) else { return false }
        e.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        return true
    }

    /// Leave the open visit (everything is saved): back to the step list on an iPhone, then the close button.
    private func closeVisit() {
        let close = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Close this visit'")).firstMatch
        if !close.exists {
            let bar = app.navigationBars.firstMatch
            if bar.exists, let b = bar.buttons.allElementsBoundByIndex.first(where: { $0.isHittable && $0.frame.minX < 140 }) {
                b.tap()
                pause(1.0)
            }
        }
        tap(close, wait: 3)
        pause(1.0)
    }
}
