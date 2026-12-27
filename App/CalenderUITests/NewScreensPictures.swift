import XCTest

/// Walks through the new screens and keeps a picture of each. A step that fails does not stop the others.
@MainActor
final class NewScreensPictures: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() async throws {
        continueAfterFailure = true
        app.launchArguments = ["-uiTesting"]
        app.launch()
    }

    private func keep(_ name: String) {
        Thread.sleep(forTimeInterval: 1.2)
        let picture = XCTAttachment(screenshot: app.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
    }

    @discardableResult
    private func tap(_ element: XCUIElement, line: UInt = #line) -> Bool {
        guard element.waitForExistence(timeout: 12) else { XCTFail("Missing: \(element)", line: line); return false }
        element.tap()
        return true
    }

    private func labelled(_ start: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", start)).firstMatch
    }

    private var title: XCUIElement { app.textFields["Title or Describe Task"].firstMatch }

    private func title(for kind: String) -> XCUIElement { app.textFields["Title or Describe \(kind)"].firstMatch }

    /// The one + button; its label says what a tap adds.
    private var plus: XCUIElement { app.buttons["smart-add"].firstMatch }

    private var wheel: XCUIElement { labelled("Areas wheel") }

    private func newProject(_ name: String) {
        guard tap(labelled("New project in")) else { return }
        let field = app.textFields["project-title"]
        guard tap(field) else { return }
        field.typeText(name)
        tap(app.buttons["Create"].firstMatch)
        XCTAssertTrue(field.waitForNonExistence(timeout: 10))
    }

    private func newTask(_ name: String, timed: Bool, picture: String? = nil) {
        guard tap(plus) else { return }
        let title = self.title
        guard tap(title) else { return }
        title.typeText(name)
        if let picture { keep(picture + ", keyboard") }
        title.typeText("\n")
        if app.buttons["Close"].firstMatch.waitForNonExistence(timeout: 6) { return }
        tap(app.buttons["Add task"].firstMatch)
    }

    func testPicturesOfTheNewScreens() {
        tap(app.buttons["room-Areas"])
        XCTAssertTrue(wheel.waitForExistence(timeout: 20))
        keep("01 Areas wheel, all")
        wheel.swipeLeft(velocity: .slow)
        keep("02 Areas wheel, one area")
        XCTAssertTrue(app.buttons["room-Areas"].isSelected, "Turning the wheel left the room")
        wheel.tap()
        keep("03 Area, empty")
        newProject("Website relaunch")
        newProject("Client onboarding handbook")
        newProject("Taxes")
        keep("04 Area, projects")
        tap(labelled("Website relaunch,"))
        keep("05 Project, empty")

        // The sheet as it opens, and its two kinds.
        if tap(plus) {
            keep("06 Add sheet, as it opens")
            if title.waitForExistence(timeout: 8) {
                app.scrollViews.firstMatch.swipeUp()
                keep("07 Add sheet, task, lower part")
                app.scrollViews.firstMatch.swipeDown()
                // That swipe may also close the sheet, which is still empty.
                if !app.buttons["Event"].firstMatch.waitForExistence(timeout: 3) {
                    tap(plus)
                    _ = app.buttons["Event"].firstMatch.waitForExistence(timeout: 8)
                }
                if app.buttons["Event"].firstMatch.exists { app.buttons["Event"].firstMatch.tap() }
                keep("08 Add sheet, event")
                // Typed text survives a swipe down, and × asks first.
                if tap(title(for: "Event")) {
                    app.typeText("Half a thought")
                    app.swipeDown(velocity: .fast)
                    XCTAssertTrue(app.buttons["Close"].firstMatch.waitForExistence(timeout: 5), "Swiping down lost what was typed")
                    tap(app.buttons["Close"].firstMatch)
                    keep("08b Add sheet, asks before closing")
                    tap(app.buttons["Discard"].firstMatch)
                    XCTAssertTrue(app.buttons["Close"].firstMatch.waitForNonExistence(timeout: 6))
                }
            }
        }
        newTask("Write the outline", timed: true)
        newTask("Collect photos +errands +home", timed: true, picture: "09 Add sheet, typed")
        keep("10 Project, with tasks")
        let done = app.buttons["Complete Write the outline"].firstMatch
        if done.waitForExistence(timeout: 5) { done.tap() } else { XCTFail("Cannot complete the new task in its project") }
        keep("11 Project, one done")
        if tap(app.buttons["project-dependencies"].firstMatch) {
            keep("11b Dependencies")
            tap(app.buttons["Done"].firstMatch)
        }
        if tap(app.buttons["Back to projects"].firstMatch) { keep("12 Area, with progress") }
        if tap(app.buttons["Back to Areas"].firstMatch) { keep("13 Areas wheel, recent projects") }

        // Areas in the bar goes back to its first screen, from any depth.
        wheel.tap()
        if tap(labelled("Website relaunch,")) {
            tap(app.buttons["room-Areas"])
            XCTAssertTrue(wheel.waitForExistence(timeout: 8), "Areas did not go back to its first screen")
        }
        XCTAssertTrue(plus.label.hasPrefix("Add: New project"), plus.label)
        if tap(plus) {
            keep("13b Areas, new project")
            tap(app.buttons["Cancel"].firstMatch)
        }
        // Holding opens the choices, and they stay to be tapped.
        plus.press(forDuration: 1.2)
        let area = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'New area'")).firstMatch
        XCTAssertTrue(area.waitForExistence(timeout: 5), "Holding + offers nothing")
        keep("13c Holding +")
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Task for today'")).firstMatch)
        XCTAssertTrue(app.buttons["Cancel"].firstMatch.waitForExistence(timeout: 8))
        keep("13d Task for today")
        app.buttons["Cancel"].firstMatch.tap()
        // One move: hold, slide up to a choice, let go.
        tap(app.buttons["room-Today"])
        XCTAssertTrue(plus.label.hasPrefix("Add: Task for today"), plus.label)
        let start = plus.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.8, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -192)),
                    withVelocity: .slow, thenHoldForDuration: 0.4)
        XCTAssertTrue(app.textFields["Title or Describe Event"].firstMatch.waitForExistence(timeout: 8),
                      "Sliding to Event did not open it")
        keep("13e Slid to Event")
        tap(app.buttons["Close"].firstMatch)

        // Every area again, so the day and Today show the new tasks.
        tap(app.buttons["room-Today"])
        tap(app.buttons["All"].firstMatch)
        tap(app.buttons["room-Calendar"])
        keep("14 Calendar")
        // The room's button brings the list back to its top.
        let tray = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'UNSCHEDULED'")).firstMatch
        if tray.waitForExistence(timeout: 5) {
            let restsAt = tray.frame.minY
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.82))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.62)))
            tap(app.buttons["room-Calendar"])
            Thread.sleep(forTimeInterval: 1.2)
            XCTAssertEqual(tray.frame.minY, restsAt, accuracy: 2, "Calendar did not scroll back to its top")
        }
        // Holding a day adds on it.
        let day = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Dec 15' OR label BEGINSWITH '15 Dec'")).firstMatch
        if day.waitForExistence(timeout: 5) {
            day.press(forDuration: 1)
            XCTAssertTrue(title.waitForExistence(timeout: 8), "Holding a day did not open the Add sheet")
            keep("14b Holding a day")
            tap(app.buttons["Close"].firstMatch)
            keep("14c Calendar, another day")
        }
        let today = app.buttons.matching(NSPredicate(format: "label CONTAINS ', today'")).firstMatch
        if tap(today) {
            keep("14d Calendar, today selected")
            tap(app.buttons["calendar-open-day"].firstMatch)
            keep("15 Day page")
            XCTAssertTrue(app.buttons["Complete Collect photos"].firstMatch.exists, "The day page cannot complete a task that has a time")
            XCTAssertFalse(app.buttons["Complete Write the outline"].firstMatch.exists, "A finished task still looks open on its day")
            if tap(app.buttons["Next day"].firstMatch) { keep("16 Day page, empty day") }
            if tap(app.buttons["Previous day"].firstMatch) {}
            tap(app.buttons["day-sheet-close"].firstMatch)
        }
        tap(app.buttons["room-Today"])
        keep("17 Today, with tasks")
        app.swipeUp()
        keep("18 Today, lower part")
        let task = app.staticTexts["Collect photos"].firstMatch
        if task.exists { task.tap(); keep("19 Editor, tags") }
    }
}
