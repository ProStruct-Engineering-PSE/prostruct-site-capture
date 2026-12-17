import XCTest

/// Walks the app on the simulator with the made-up demo server and saves a screenshot of each screen.
/// Used by `.github/workflows/screenshots.yml` (commit message containing "[screenshots]"). Not a pass/fail test:
/// a step that can't be reached is skipped and the tour goes on, so one changed label doesn't lose every picture.
/// Pictures go to $SCREENSHOT_DIR (set with TEST_RUNNER_SCREENSHOT_DIR) and are also kept as test attachments.
final class ScreenshotTour: XCTestCase {
    private var app: XCUIApplication!
    private var count = 0
    private var prefix = ""
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    override func setUp() {
        continueAfterFailure = true
        app = XCUIApplication()
        // Hides the test-build bar and the server picker: the pictures show the app as an engineer sees it.
        app.launchArguments = ["-screenshotMode"]
        let env = ProcessInfo.processInfo.environment
        prefix = env["SCREENSHOT_PREFIX"] ?? (isPad ? "ipad" : "iphone")
        // Location, microphone and camera prompts: allow, so the tour isn't stopped by a system alert.
        addUIInterruptionMonitor(withDescription: "System alerts") { alert in
            for label in ["Allow While Using App", "Allow Once", "Allow", "OK"] where alert.buttons[label].exists {
                alert.buttons[label].tap(); return true
            }
            return false
        }
    }

    func testTour() {
        app.launch()
        signIn()
        shot("projects")

        // A kind of project Site Capture isn't set up for yet (the made-up deck project): the note it shows.
        let deck = app.staticTexts.matching(NSPredicate(format: "label CONTAINS '15 Sample Court'")).firstMatch
        if tapIfExists(deck, wait: 3) {
            sleep(1)
            shot("project-not-set-up")
            let backButton = app.navigationBars.buttons.element(boundBy: 0)
            if backButton.exists { backButton.tap(); sleep(1) }
        }

        // A project from the demo server.
        let firstProject = app.cells.element(boundBy: 0)
        if firstProject.waitForExistence(timeout: 10) {
            firstProject.tap()
            sleep(1)
            pickJobTypeIfNeeded()
            tapIfExists(app.buttons["Download for offline use"], wait: 2)
            sleep(3)
            shot("project-detail")
            let start = app.buttons["Start visit"]
            if start.waitForExistence(timeout: 5) {
                if !start.isHittable { app.swipeUp() }
                start.tap()
                tapIfExists(app.buttons["Start anyway"], wait: 2)
            }
        }

        // The visit: the step list, then each step.
        sleep(3)
        shot("visit-steps")
        let steps = ["Arrive", "Building setup", "Rooms", "Wall types", "Structure", "Site", "Utilities",
                     "Tape checks", "Office questions", "Review and finish"]
        for step in steps {
            guard openStep(step) else { continue }
            sleep(2)
            shot("step-" + step.lowercased().replacingOccurrences(of: " ", with: "-"))
            if step == "Arrive" {
                app.swipeUp(); shot("step-arrive-lower"); app.swipeDown()
                if tapIfExists(app.buttons["Photos and notes"], wait: 2) {
                    sleep(1); shot("photos-and-notes")
                    if !tapIfExists(app.buttons["Done"], wait: 2) { tapIfExists(app.buttons["Close"], wait: 1) }
                }
            }
            if step == "Wall types", tapIfExists(app.buttons["Add a wall type"], wait: 2) {
                sleep(2)
                shot("form-wall-type")
                tapIfExists(app.buttons["Cancel"], wait: 2)
                tapIfExists(app.buttons["Discard changes"], wait: 1)
            }
            if step == "Review and finish" { app.swipeUp(); shot("step-review-lower") }
            back()
        }

        // Out of the visit: the other tabs.
        let close = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Close this visit'")).firstMatch
        if !close.exists { back() }
        tapIfExists(close, wait: 3)
        if tapIfExists(app.tabBars.buttons["Visits"], wait: 5) || tapIfExists(app.buttons["Visits"], wait: 2) {
            sleep(1); shot("visits")
        }
        if tapIfExists(app.tabBars.buttons["Settings"], wait: 3) || tapIfExists(app.buttons["Settings"], wait: 2) {
            sleep(1); shot("settings")
        }
    }

    // MARK: steps of the tour

    private func signIn() {
        let email = app.textFields["name@company.com"]
        guard email.waitForExistence(timeout: 15) else { return }
        sleep(1)
        shot("sign-in")
        // Debug builds may open on the dev server: switch to the made-up demo server.
        if !app.staticTexts["Demo: any email works. Any 6-digit code works except 000000."].exists {
            let server = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Server'")).firstMatch
            if tapIfExists(server, wait: 2) {
                let demo = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Demo server'")).firstMatch
                if !tapIfExists(demo, wait: 2) {
                    tapIfExists(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Demo server'")).firstMatch,
                                wait: 1)
                }
                sleep(1)
            }
        }
        email.tap()
        email.typeText("engineer@example.com")
        tapIfExists(app.buttons["Send me a code"], wait: 2)
        let code = app.textFields["Code from the email"]
        if code.waitForExistence(timeout: 10) {
            code.tap()
            code.typeText("12345")
            code.typeText("6")  // the sixth digit signs in by itself
            sleep(3)
            if code.exists { tapIfExists(app.buttons["Sign in"].firstMatch, wait: 2) }
        }
        sleep(3)
    }

    private func pickJobTypeIfNeeded() {
        let start = app.buttons["Start visit"]
        guard start.waitForExistence(timeout: 5), !start.isEnabled else { return }
        let picker = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Job type'")).firstMatch
        guard tapIfExists(picker, wait: 2) else { return }
        for label in ["Remodel", "Addition", "ADU", "Garage conversion"] {
            if tapIfExists(app.buttons[label], wait: 1) { return }
        }
    }

    /// Opens a step from the visit's step list (iPhone: the list is the first screen; iPad: it sits on the left).
    private func openStep(_ title: String) -> Bool {
        // Already open (a new visit opens on Arrive): nothing to tap.
        if app.navigationBars[title].exists || app.navigationBars.staticTexts[title].exists { return true }
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
        if tapIfExists(row, wait: 2) { return true }
        // Lists and forms only create the rows on screen: scroll down looking for the row (or the step's
        // "Next: …" button at the end of a long form), then back up.
        for _ in 0..<8 {
            app.swipeUp()
            if row.exists, tapIfExists(row, wait: 1) { return true }
        }
        for _ in 0..<8 {
            app.swipeDown()
            if row.exists, tapIfExists(row, wait: 1) { return true }
        }
        return false
    }

    /// iPhone: back from a step to the step list. Never the "close this visit" button.
    private func back() {
        guard !isPad else { return }
        let bar = app.navigationBars.firstMatch
        guard bar.exists else { return }
        let buttons = bar.buttons.allElementsBoundByIndex
        if let b = buttons.first(where: { !$0.label.hasPrefix("Close this visit") && $0.label != "Photos and notes" }),
           b.isHittable, b.frame.minX < 120 {
            b.tap()
            sleep(1)
        }
    }

    // MARK: helpers

    @discardableResult
    private func tapIfExists(_ e: XCUIElement, wait: TimeInterval) -> Bool {
        guard e.waitForExistence(timeout: wait) else { return false }
        // Long forms: the control (e.g. "Next: …" at the bottom) can be several screens away, in either direction.
        var tries = 0
        while !e.isHittable && tries < 8 { app.swipeUp(); tries += 1 }
        tries = 0
        while !e.isHittable && tries < 10 { app.swipeDown(); tries += 1 }
        if e.isHittable { e.tap(); return true }
        // Visible but reported as covered (e.g. next to the keyboard): tap where it is drawn.
        let f = e.frame, screen = app.frame
        guard !f.isEmpty, screen.contains(CGPoint(x: f.midX, y: f.midY)) else { return false }
        e.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        return true
    }

    private func shot(_ name: String) {
        count += 1
        let file = String(format: "%@-%02d-%@", prefix, count, name)
        let png = XCUIScreen.main.screenshot().pngRepresentation
        let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
        attachment.name = file
        attachment.lifetime = .keepAlways
        add(attachment)
        if let dir = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"], !dir.isEmpty {
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            try? png.write(to: URL(fileURLWithPath: dir).appendingPathComponent(file + ".png"))
        }
    }
}
