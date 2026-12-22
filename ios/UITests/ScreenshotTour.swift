import UIKit
import XCTest

/// Walks the app on the simulator with the made-up demo server and saves a screenshot of each screen.
/// Used by `.github/workflows/screenshots.yml` (commit message containing "[screenshots]"). Not a pass/fail test:
/// a step that can't be reached is skipped and the tour goes on, so one changed label doesn't lose every picture.
/// Pictures go to $SCREENSHOT_DIR (set with TEST_RUNNER_SCREENSHOT_DIR) and are also kept as test attachments.
///
/// One tour per kind of visit, each starting the app fresh and each with its own part in the file names, so the
/// pictures of two tours never get the same name:
/// - `testTour`: a full visit ("Everything") on the remodel project: `iphone-01-…`
/// - `testTourGarage`: the project with no job type, set to garage conversion: `iphone-garage-01-…`
/// - `testTourStructureOnly`: a structure-only visit on the ADU project: `iphone-structure-01-…`
/// - `testTourVerifyDrawings`: a check-existing-drawings visit, with pins on a drawing: `iphone-drawings-01-…`
/// - `testTourWithFakeScan`: a full visit with the made-up room of `-fakeScan` (a simulator has no LiDAR): `iphone-scan-01-…`
///
/// These are simulator pictures with made-up data. They show how the screens look; they prove nothing about the
/// camera, LiDAR, RoomPlan, offline use or uploads on a real device.
final class ScreenshotTour: XCTestCase {
    private var app: XCUIApplication!
    private var count = 0
    private var prefix = ""
    /// The tour's own part of the file names ("" for the full tour).
    private var part = ""
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    override func setUp() {
        continueAfterFailure = true
        app = XCUIApplication()
        // Hides the test-build bar and the server picker: the pictures show the app as an engineer sees it.
        app.launchArguments = ["-screenshotMode"]
        let env = ProcessInfo.processInfo.environment
        prefix = env["SCREENSHOT_PREFIX"] ?? (isPad ? "ipad" : "iphone")
        count = 0
        // iPad on its side: the step list stays on the left next to the step, as it is used on a table or a tripod.
        if isPad { XCUIDevice.shared.orientation = .landscapeLeft }
        // Location, microphone and camera prompts: allow, so the tour isn't stopped by a system alert.
        addUIInterruptionMonitor(withDescription: "System alerts") { alert in
            for label in ["Allow While Using App", "Allow Once", "Allow", "OK"] where alert.buttons[label].exists {
                alert.buttons[label].tap(); return true
            }
            return false
        }
    }

    // MARK: the tours

    /// A full visit on the made-up remodel project: every step, and the forms round 3 added to.
    func testTour() {
        part = ""
        launch()
        signIn(pictures: true)
        shot("projects")

        // A kind of project Site Capture isn't set up for yet (the made-up deck project): the note it shows.
        if openProject("15 Sample Court") {
            pause(1)
            shot("project-not-set-up")
            let backButton = app.navigationBars.buttons.element(boundBy: 0)
            if backButton.exists { backButton.tap(); pause(1) }
        }

        guard openProject("100 Example Street") else { return }
        setUpProject(mode: "full")
        shot("mode-chooser")
        drag(up: true); pause(1)
        shot("project-detail-lower")
        guard startVisit() else { shot("visit-did-not-start"); return }

        shot("step-arrive")
        if tap(app.buttons["Photos and notes"], wait: 2) {
            pause(1); shot("photos-and-notes")
            if !tap(app.buttons["Done"], wait: 2) { tap(app.buttons["Close"], wait: 1) }
            pause(1)
        }
        showStepList()
        shot("visit-steps")

        if openStep("Building setup") {
            shot("step-building-setup")
            buildingForm()
            form("First floor", "form-floor")
        }
        if openStep("Rooms") { shot("step-rooms") }
        if openStep("Wall types") { shot("step-wall-types") }
        if openStep("Structure") {
            pages("step-structure", max: 5)
            form("Foundation", "form-foundation", max: 9)
            form("Roofing", "form-roofing", max: 4)
            form("Chimney", "form-chimney", max: 8)
            form("Under a new post", "form-under-new-post", max: 4)
            framingOnPlan("framing-on-plan", place: false)
        }
        for step in ["Site", "Utilities", "Tape checks", "Office questions"] where openStep(step) {
            shot("step-" + step.lowercased().replacingOccurrences(of: " ", with: "-"))
        }
        if openStep("Review and finish") { pages("step-review", max: 3) }

        // Out of the visit: the other tabs.
        closeVisit()
        if tap(app.tabBars.buttons["Visits"].firstMatch, wait: 5) || tap(app.buttons["Visits"].firstMatch, wait: 2) {
            pause(1); shot("visits")
        }
        if tap(app.tabBars.buttons["Settings"].firstMatch, wait: 3) || tap(app.buttons["Settings"].firstMatch, wait: 2) {
            pause(1); shot("settings")
        }
    }

    /// The made-up project with no job type in Design Hub, set to "Garage Conversion" on site: the garage-only rows
    /// (slab moisture barrier, attic clear height).
    func testTourGarage() {
        part = "garage"
        launch()
        signIn(pictures: false)
        guard openProject("7 Placeholder Lane") else { return }
        pause(1)
        shot("project-no-job-type")
        pickJobType("Garage Conversion", picture: "job-type-choices")
        setUpProject(mode: "full")
        shot("mode-chooser")
        guard startVisit() else { shot("visit-did-not-start"); return }
        if openStep("Structure") {
            pages("step-structure", max: 5)
            form("Foundation", "form-foundation", max: 9)
            form("Attic clear height", "form-attic-clear-height", max: 5)
        }
        closeVisit()
    }

    /// A structure-only visit on the made-up ADU project: the step list with its optional steps, a joist, and the
    /// framing-on-plan screen on a floor with no scan (the sketch grid).
    func testTourStructureOnly() {
        part = "structure"
        launch()
        signIn(pictures: false)
        guard openProject("22 Sample Avenue") else { return }
        setUpProject(mode: "structure_only")
        shot("mode-chooser")
        guard startVisit() else { shot("visit-did-not-start"); return }
        showStepList()
        stepListPictures("structure-only-steps")
        visitTypeSheet()
        if openStep("Building setup") {
            shot("step-building-setup")
            form("First floor", "form-floor")
        }
        if openStep("Structure") {
            pages("step-structure", max: 5)
            if reach(card("Floor joists")) { saveAJoist(picture: "form-joist") }
            framingOnPlan("framing-on-plan", place: true)
            pause(1); shot("step-structure-after")
        }
        if openStep("Site") { pages("step-site", max: 3) }
        if openStep("Rooms") {
            // D-R3-4: nothing done on an optional step reads "Optional" in grey.
            _ = app.staticTexts["step-badge-optional"].waitForExistence(timeout: 3)
            shot("step-rooms-optional")
        }
        if openStep("Review and finish") { pages("step-review", max: 3) }
        closeVisit()
    }

    /// A check-existing-drawings visit on the made-up remodel project: the Check drawings step, and three pins on the
    /// made-up drawing ("different" with a joist entered, "can't verify" with a reason, "as drawn").
    func testTourVerifyDrawings() {
        part = "drawings"
        launch()
        signIn(pictures: false)
        guard openProject("100 Example Street") else { return }
        setUpProject(mode: "verify_drawings")
        shot("mode-chooser")
        guard startVisit() else { shot("visit-did-not-start"); return }
        showStepList()
        stepListPictures("check-drawings-steps")
        guard openStep("Check drawings") else { closeVisit(); return }
        pause(1)
        shot("check-drawings-step")
        var drawing = app.buttons["drawing-F1"]
        if !drawing.waitForExistence(timeout: 3) { drawing = card("Existing floor plan") }
        if reach(drawing) {
            if app.buttons["add-pin"].waitForExistence(timeout: 6) {
                pause(2)
                shot("drawing-open")
                pin(x: 0.5, y: 0.42, item: "FR-1", status: "different", name: "pin-different", first: true)
                pause(1); shot("check-drawings-pin")
                pin(x: 0.25, y: 0.30, item: "FN-1", status: "cant_verify", name: "pin-cant-verify")
                pin(x: 0.75, y: 0.52, item: "RF-1", status: "confirmed", name: "pin-as-drawn")
                pause(1); shot("check-drawings-pins")
                // A pin is 34 pt on screen and opens with a tap near it (round 3 review: it was about 10 pt).
                // Just beside the "can't verify" pin (put at 0.25, 0.30): within 22 pt, not on the marker.
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.30)).withOffset(CGVector(dx: 14, dy: 10)).tap()
                let opened = app.navigationBars.matching(NSPredicate(format: "identifier BEGINSWITH 'Pin '")).firstMatch
                if opened.waitForExistence(timeout: 4) {
                    pause(1); shot("pin-opened-by-tap")
                    tap(top("Cancel"), wait: 2); pause(1)
                }
                // Every pin by name, and one opened again.
                if tap(app.buttons["Pins"], wait: 2) {
                    pause(1); shot("pins-menu")
                    let first = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Pin 1'")).firstMatch
                    if tap(first, wait: 2), app.navigationBars["Pin 1"].waitForExistence(timeout: 4) {
                        pause(1); pages("pin-open-again", max: 3)
                        tap(top("Cancel"), wait: 2); pause(1)
                    } else {
                        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)).tap(); pause(1)
                    }
                }
            }
            tap(app.navigationBars.buttons["Done"].firstMatch, wait: 2)
            pause(1.5)
            shot("check-drawings-step-after")
        }
        if openStep("Structure") { pages("step-structure", max: 5) }
        if openStep("Review and finish") { pages("step-review", max: 3) }
        closeVisit()
    }

    /// A full visit with the made-up room of `-fakeScan` (a simulator has no LiDAR, so this is NOT a real scan): the
    /// wall type form, and framing on the plan of a "scanned" floor.
    func testTourWithFakeScan() {
        part = "scan"
        launch(extra: ["-fakeScan"])
        signIn(pictures: false)
        guard openProject("100 Example Street") else { return }
        setUpProject(mode: "full")
        guard startVisit() else { shot("visit-did-not-start"); return }
        guard openStep("Rooms") else { closeVisit(); return }
        if scanARoom() {
            pause(1); shot("step-rooms-scanned")
            if openStep("Wall types") {
                shot("step-wall-types")
                form("Measure a wall", "form-wall-type", max: 6)
            }
            if openStep("Structure") { framingOnPlan("framing-on-plan-scanned", place: false) }
        }
        closeVisit()
    }

    // MARK: getting into a visit

    private func launch(extra: [String] = []) {
        app.launchArguments = ["-screenshotMode"] + extra
        app.launch()
    }

    private func signIn(pictures: Bool) {
        let email = app.textFields["name@company.com"]
        guard email.waitForExistence(timeout: 20) else { return }
        pause(1)
        if pictures { shot("sign-in") }
        // Debug builds may open on the dev server: switch to the made-up demo server.
        if !app.staticTexts["Demo: any email works. Any 6-digit code works except 000000."].exists {
            let server = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Server'")).firstMatch
            if tap(server, wait: 2) {
                let demo = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Demo server'")).firstMatch
                if !tap(demo, wait: 2) {
                    tap(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Demo server'")).firstMatch, wait: 1)
                }
                pause(1)
            }
        }
        email.tap()
        email.typeText("engineer@example.com")
        tap(app.buttons["Continue"], wait: 2)
        let code = app.textFields["Code from the email"]
        if code.waitForExistence(timeout: 10) {
            code.tap()
            code.typeText("12345")
            code.typeText("6")  // the sixth digit signs in by itself
            pause(3)
            if code.exists { tap(app.buttons["Sign in"].firstMatch, wait: 2) }
        }
        pause(3)
    }

    /// Opens a project from the list by a part of its made-up address.
    private func openProject(_ street: String) -> Bool {
        let row = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", street)).firstMatch
        guard row.waitForExistence(timeout: 15) else { return false }
        guard reach(row) else { return false }
        pause(1.5)
        return true
    }

    /// The project screen's job type picker (only needed when Design Hub has no job type).
    private func pickJobType(_ label: String, picture: String?) {
        var picker = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Job type'")).firstMatch
        if !picker.waitForExistence(timeout: 3) { picker = app.staticTexts["Pick the job type"] }
        guard reach(picker) else { return }
        pause(1)
        if let picture { shot(picture) }
        if !tap(app.buttons[label], wait: 2) {
            // The menu did not open as expected: close whatever is open.
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).tap()
        }
        pause(1)
    }

    /// On the project screen: download for offline use (the drawings and the office's questions), then pick the
    /// visit type. `mode` is the visit type as the package writes it: full, structure_only, verify_drawings.
    private func setUpProject(mode: String) {
        if tap(app.buttons["Download for offline use"], wait: 4) {
            _ = app.buttons["Start visit"].waitForExistence(timeout: 20)
            pause(2)
        }
        let row = app.buttons["visit-mode-\(mode)"]
        if reach(row) { pause(1) }
    }

    /// Taps Start visit and waits for the visit to open (a new visit opens on Arrive).
    private func startVisit() -> Bool {
        var start = app.buttons["Start visit"]
        if !start.waitForExistence(timeout: 6) { start = app.buttons["Start without downloading"] }
        guard tap(start, wait: 2) else { return false }
        tap(app.buttons["Start anyway"], wait: 2)
        let opened = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Next: '")).firstMatch
        let ok = opened.waitForExistence(timeout: 12) || app.buttons["visit-mode-row"].exists
        pause(2)
        return ok
    }

    // MARK: moving around a visit

    /// The step list. iPhone: one screen back from a step. iPad on its side: always on the left.
    private func showStepList() {
        let modeRow = app.buttons["visit-mode-row"]
        if modeRow.exists { return }
        if isPad {
            // The list is hidden (iPad upright): its button is at the left of the bar.
            for name in ["ToggleSidebar", "Show Sidebar"] where tap(app.buttons[name], wait: 1) { break }
        } else {
            back()
        }
        _ = modeRow.waitForExistence(timeout: 3)
    }

    /// The visit's "Visit type" sheet and the question asked before the type changes (D-R3-1). Cancelled both times:
    /// the visit keeps its type. On iPhone the list is scrolled back to the top first, so the row is not under the bar
    /// (the earlier iPhone picture of this sheet was the step list again).
    private func visitTypeSheet() {
        if !isPad { for _ in 0..<3 { drag(up: false) }; pause(1) }
        guard reach(app.buttons["visit-mode-row"], downFirst: false),
              app.navigationBars["Visit type"].waitForExistence(timeout: 4) else {
            shot("visit-type-sheet-did-not-open"); return
        }
        pause(1.5); shot("visit-type-sheet")
        if tap(app.buttons["visit-mode-full"], wait: 2), app.alerts.firstMatch.waitForExistence(timeout: 4) {
            pause(1); shot("visit-type-confirm")
            tap(app.alerts.buttons["Cancel"], wait: 2); pause(1)
        }
        tap(top("Cancel"), wait: 2); pause(1)
    }

    /// Opens a step from the step list.
    private func openStep(_ title: String) -> Bool {
        showStepList()
        let rows = NSPredicate(format: "label BEGINSWITH %@ AND NOT (label BEGINSWITH 'Next')", title)
        var row = app.buttons.matching(rows).firstMatch
        if !row.waitForExistence(timeout: 2) { row = app.cells.matching(rows).firstMatch }
        if !row.waitForExistence(timeout: 1) { row = app.staticTexts[title] }
        if !row.waitForExistence(timeout: 1) { row = app.descendants(matching: .any).matching(rows).firstMatch }
        guard reach(row, x: isPad ? 0.1 : nil) else { return false }
        _ = app.staticTexts[title].waitForExistence(timeout: 3)
        pause(1.5)
        return true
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
            pause(1)
        }
    }

    /// Leaves the open visit (everything is saved).
    private func closeVisit() {
        showStepList()
        let close = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Close this visit'")).firstMatch
        tap(close, wait: 3)
        pause(1.5)
    }

    /// The step list in pictures (on an iPhone it can be longer than the screen).
    private func stepListPictures(_ name: String) {
        if isPad { shot(name) } else { pages(name, max: 2) }
    }

    // MARK: forms

    /// A card on a step, by the start of its title.
    private func card(_ start: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", start)).firstMatch
    }

    /// The topmost bar button with this name (a form can be open on top of another sheet).
    private func top(_ name: String) -> XCUIElement {
        let all = app.navigationBars.buttons.matching(NSPredicate(format: "label == %@ OR identifier == %@", name, name))
        let n = all.count
        return n > 1 ? all.element(boundBy: n - 1) : all.firstMatch
    }

    /// Opens a card's form, takes a picture of every part of it, and closes it without saving.
    private func form(_ title: String, _ name: String, max: Int = 6) {
        guard reach(card(title)) else { return }
        guard top("Cancel").waitForExistence(timeout: 4) else { return }
        pause(1)
        pages(name, max: max)
        closeForm()
    }

    private func closeForm() {
        guard tap(top("Cancel"), wait: 2) else { return }
        tap(app.buttons["Discard changes"].firstMatch, wait: 1.5)
        pause(1)
    }

    /// The Building setup form: a corner picked, every part of the form, and the outside wall finish choices.
    private func buildingForm() {
        guard reach(card("Main house")), top("Cancel").waitForExistence(timeout: 4) else { return }
        pause(1)
        tap(app.buttons["Front-left corner"], wait: 2)
        pause(1)
        pages("form-building", max: 6)
        let finish = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Outside wall finish'")).firstMatch
        if reach(finish, downFirst: false) {
            pause(1)
            shot("form-building-wall-finish-choices")
            if !tap(app.buttons["Stucco"], wait: 2) {
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).tap()
            }
            pause(1)
        }
        closeForm()
    }

    /// In an open member form: say where it is, pick 2x8, mark the rest "can't check" and save.
    /// True when the form closed (it saved).
    @discardableResult
    private func saveAJoist(picture: String?) -> Bool {
        let place = app.textFields["Where (e.g. over the kitchen)"]
        guard place.waitForExistence(timeout: 5) else { return false }
        pause(1)
        place.tap()
        place.typeText("Over the kitchen\n")
        tap(app.toolbars.buttons["Done"], wait: 1)  // the keyboard's own Done, if the keyboard is still up
        pause(1)
        let size = app.buttons["2x8"]
        reach(size)
        // "Can't check the rest" is a menu; its "No access" is the last button of that name (a field's own menu
        // can have one too), so pick the last one instead of failing on several.
        let rest = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "check the rest")).firstMatch
        // It is the last part of a long form: further down than `reach` looks before turning back.
        for _ in 0..<16 where !(rest.exists && rest.isHittable) { drag(up: true); pause(0.4) }
        if reach(rest) {
            pause(1.5)
            if !pickNoAccess() {
                // The menu did not open (or closed): open it once more where it is drawn.
                rest.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)).tap()
                pause(1.5)
                if let picture { shot(picture + "-rest-menu") }
                _ = pickNoAccess()
            }
            pause(1)
        }
        if let picture { shot(picture) }
        tap(top("Save"), wait: 2)
        pause(2.5)
        if size.exists {
            // Still open: the form refused to save. Keep a picture of why, then leave it.
            shot((picture ?? "form-joist") + "-not-saved")
            closeForm()
            return false
        }
        return true
    }

    /// In an open "Can't check the rest" menu: tap its "No access". True when the form then says what it marked.
    private func pickNoAccess() -> Bool {
        let items = app.buttons.matching(NSPredicate(format: "label == %@", "No access")).allElementsBoundByIndex
        guard let item = items.last(where: { $0.exists && $0.isHittable }) ?? items.last else { return false }
        if item.isHittable { item.tap() } else { item.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap() }
        pause(1)
        return app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "marked \"can't check\"")).firstMatch
            .waitForExistence(timeout: 2)
    }

    // MARK: drawing pins

    /// Adds one pin: Add pin, a tap on the drawing, the checklist item, what was found, why there is no photo, Save.
    private func pin(x: CGFloat, y: CGFloat, item: String, status: String, name: String, first: Bool = false) {
        guard tap(app.buttons["add-pin"], wait: 3) else { return }
        pause(1)
        if first { shot("add-pin-hint") }
        app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)).tap()
        let sheet = app.navigationBars["New pin"]
        guard sheet.waitForExistence(timeout: 5) else {
            // The tap did not land on the page: keep a picture, stop adding.
            shot(name + "-no-sheet")
            tap(app.buttons["Cancel"].firstMatch, wait: 1)
            return
        }
        pause(1)
        if first { shot("pin-choose-item") }
        guard reach(app.buttons["pin-item-\(item)"]) else {
            shot(name + "-item-not-found")
            tap(top("Cancel"), wait: 2); pause(1)
            return
        }
        pause(1)
        if first { shot("pin-what-did-you-find") }
        reach(app.buttons["pin-status-\(status)"])
        pause(1)
        if status == "different" {
            // The checklist item's own form: what is there instead.
            if reach(app.buttons["Enter what you found"]) { saveAJoist(picture: name + "-form") }
            pause(1)
        }
        if status == "cant_verify" { reach(app.buttons["No access"]) }
        reach(app.buttons["Nothing to see in a photo"])
        pause(1)
        for _ in 0..<3 { drag(up: false) }
        pause(1.5)
        pages(name, max: 3)
        tap(top("Save"), wait: 2)
        pause(2)
        if sheet.exists {
            shot(name + "-not-saved")
            // Cancel on a pin with something typed asks first (round 3 fixes).
            tap(top("Cancel"), wait: 2); pause(1)
            tap(app.buttons["Discard changes"].firstMatch, wait: 2); pause(1)
        }
    }

    // MARK: framing on the plan

    /// The plan drawing on the framing screen.
    private var plan: XCUIElement {
        let drawn = NSPredicate(format: "label BEGINSWITH 'Sketch, not to scale, with' OR label BEGINSWITH 'Floor plan with'")
        let canvas = app.descendants(matching: .any).matching(drawn).firstMatch
        if canvas.waitForExistence(timeout: 2) { return canvas }
        return app.descendants(matching: .any).matching(identifier: "framing-plan").firstMatch
    }

    /// Opens "Framing on the plan" from the Structure step. With `place`, drags an area and puts the saved joist on
    /// it; then taps one spot to show what can go there.
    private func framingOnPlan(_ name: String, place: Bool) {
        guard reach(card("Framing on the plan")) else { return }
        let done = app.buttons["framing-done"]
        guard done.waitForExistence(timeout: 5) else { return }
        pause(1.5)
        shot(name)
        let plan = self.plan
        if plan.exists {
            if place {
                let from = plan.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.25))
                let to = plan.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.75))
                from.press(forDuration: 0.2, thenDragTo: to)
                if app.navigationBars["What did you draw?"].waitForExistence(timeout: 4) {
                    pause(1)
                    shot(name + "-what-did-you-draw")
                    // The joist saved a moment ago is offered by name ("… · 2x8 …"); the sheet's one is the last.
                    let offered = app.buttons.matching(NSPredicate(format: "label CONTAINS ' · '"))
                    let n = offered.count
                    if n > 0, tap(offered.element(boundBy: n - 1), wait: 1),
                       app.navigationBars["On the plan"].waitForExistence(timeout: 4) {
                        pause(1)
                        shot(name + "-placed-sheet")
                        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Left to right'")).firstMatch, wait: 1)
                        pause(1)
                        tap(app.navigationBars["On the plan"].buttons["Done"], wait: 2)
                        pause(1.5)
                        shot(name + "-placed")
                    } else {
                        tap(top("Cancel"), wait: 1); pause(1)
                    }
                }
            }
            if place {
                // A beam (drag a line, "New beam", its form) and a post (a tap, "New post", its form).
                newMemberOnPlan(drag: (CGVector(dx: 0.15, dy: 0.12), CGVector(dx: 0.8, dy: 0.12)), name: name + "-beam")
                newMemberOnPlan(drag: nil, at: CGVector(dx: 0.85, dy: 0.5), name: name + "-post")
                pause(1.5)
                shot(name + "-post-and-beam")
            }
            plan.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.5)).tap()
            if app.navigationBars["What is here?"].waitForExistence(timeout: 4) {
                pause(1)
                shot(name + "-what-is-here")
                tap(top("Cancel"), wait: 2); pause(1)
            }
        }
        tap(done, wait: 2)
        pause(1.5)
    }

    /// Draws on the plan (a drag, or a tap at `at`), picks "New …" (a beam for a drag, a post for a tap), fills the
    /// member form and closes the placed member's sheet.
    private func newMemberOnPlan(drag: (CGVector, CGVector)?, at: CGVector = .zero, name: String) {
        let plan = self.plan
        guard plan.exists else { return }
        if let drag {
            plan.coordinate(withNormalizedOffset: drag.0).press(forDuration: 0.2, thenDragTo: plan.coordinate(withNormalizedOffset: drag.1))
        } else {
            plan.coordinate(withNormalizedOffset: at).tap()
        }
        let sheet = app.navigationBars[drag == nil ? "What is here?" : "What did you draw?"]
        guard sheet.waitForExistence(timeout: 4) else { shot(name + "-no-sheet"); return }
        pause(1)
        let word = drag == nil ? "New post" : "New beam"
        guard reach(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", word)).firstMatch) else {
            shot(name + "-no-new"); tap(top("Cancel"), wait: 2); pause(1); return
        }
        pause(1.5)
        guard saveAJoist(picture: name + "-form") else { return }
        if app.navigationBars["On the plan"].waitForExistence(timeout: 5) {
            pause(1)
            shot(name + "-placed-sheet")
            tap(app.navigationBars["On the plan"].buttons["Done"], wait: 2)
            pause(1)
        }
    }

    // MARK: the made-up room scan (-fakeScan)

    /// Scans the made-up "Kitchen" and comes back to the Rooms step. False when the scan screen did not open.
    private func scanARoom() -> Bool {
        guard reach(card("Scan a room")) else { return false }
        guard tap(app.buttons["Kitchen"].firstMatch, wait: 6) else { leaveScan(); return false }
        pause(1)
        shot("scan-choose-room")
        guard reach(app.buttons["start-room-scan"]) else { leaveScan(); return false }
        let finish = app.buttons["finish-scan"]
        guard finish.waitForExistence(timeout: 8) else { leaveScan(); return false }
        pause(16)  // the made-up walls turn up one by one; the room is whole after about 12 seconds
        shot("scan-camera")
        finish.tap()
        tap(app.alerts.buttons["Finish anyway"], wait: 2)
        let good = app.buttons.matching(NSPredicate(format: "label == 'Looks good' OR label == 'Keep it'")).firstMatch
        if good.waitForExistence(timeout: 10) {
            pause(1.5)
            shot("scan-result")
            good.tap()
            pause(1.5)
        }
        leaveScan()
        return true
    }

    private func leaveScan() {
        tap(app.navigationBars.buttons["Done"].firstMatch, wait: 3)
        tap(app.alerts.buttons["Leave"], wait: 2)
        pause(1.5)
    }

    // MARK: helpers

    private func pause(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

    /// Where a slow drag is made to scroll. iPhone: the right edge, clear of every control. iPad on its side: the
    /// middle of the step (and of a form sheet), to the right of the step list.
    private var scrollX: CGFloat { isPad ? 0.62 : 0.97 }

    /// One slow drag with no fling, so nothing is jumped over. `up` moves the content up (shows what is further down).
    private func drag(up: Bool, x: CGFloat? = nil) {
        let dx = x ?? scrollX
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: dx, dy: up ? 0.68 : 0.34))
        let to = app.coordinate(withNormalizedOffset: CGVector(dx: dx, dy: up ? 0.30 : 0.72))
        from.press(forDuration: 0.05, thenDragTo: to)
    }

    /// Scrolls until the element is on screen, clear of the bars. Lists and forms only create the rows near the
    /// screen, so an element that doesn't exist yet is looked for further down first, then back up (or the other
    /// way round with `downFirst: false`).
    private func bring(_ e: XCUIElement, x: CGFloat? = nil, downFirst: Bool = true) -> Bool {
        _ = e.waitForExistence(timeout: 2)
        let h = app.frame.height
        var missing = 0
        for _ in 0..<18 {
            if e.exists {
                let y = e.frame.midY
                if y > h * 0.17 && y < h * 0.80 { return true }
                drag(up: y >= h * 0.80, x: x)
            } else {
                missing += 1
                if missing > 12 { return false }
                drag(up: (missing <= 6) == downFirst, x: x)
            }
            pause(0.3)
        }
        return e.exists
    }

    /// Scrolls to the element and taps it.
    @discardableResult
    private func reach(_ e: XCUIElement, x: CGFloat? = nil, downFirst: Bool = true) -> Bool {
        // Already in view (a bar button, a menu entry, a row near the top): no scrolling.
        if e.waitForExistence(timeout: 1), e.isHittable, e.frame.midY < app.frame.height * 0.80 { e.tap(); return true }
        guard bring(e, x: x, downFirst: downFirst) else { return false }
        return tap(e, wait: 0.5)
    }

    @discardableResult
    private func tap(_ e: XCUIElement, wait: TimeInterval) -> Bool {
        guard e.waitForExistence(timeout: wait) else { return false }
        if e.isHittable { e.tap(); return true }
        // Visible but reported as covered: tap where it is drawn.
        let f = e.frame, screen = app.frame
        guard !f.isEmpty, screen.contains(CGPoint(x: f.midX, y: f.midY)) else { return false }
        e.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        return true
    }

    /// The screen as a PNG, the right way up.
    private func capture() -> Data {
        let screenshot = XCUIScreen.main.screenshot()
        guard isPad else { return screenshot.pngRepresentation }
        // On its side the picture carries "turned" as a note only; drawing it once makes the turn real.
        let image = screenshot.image
        let format = UIGraphicsImageRendererFormat()
        format.scale = image.scale
        let drawn = UIGraphicsImageRenderer(size: image.size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: image.size))
        }
        return drawn.pngData() ?? screenshot.pngRepresentation
    }

    private func shot(_ name: String) { save(capture(), name) }

    /// A long screen in pictures: one, a slow drag, the next, until nothing moves any more (or `max` pictures).
    private func pages(_ name: String, max: Int) {
        var last = Data()
        for n in 1...max {
            let png = capture()
            if png == last { break }
            save(png, n == 1 ? name : "\(name)-\(n)")
            last = png
            if n == max { break }
            drag(up: true)
            pause(1.6)  // the scroll bar and the touch dot fade out
        }
    }

    private func save(_ png: Data, _ name: String) {
        count += 1
        let start = part.isEmpty ? prefix : "\(prefix)-\(part)"
        let file = String(format: "%@-%02d-%@", start, count, name)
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
