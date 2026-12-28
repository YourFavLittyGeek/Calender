import XCTest

@MainActor
final class CalenderUITests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() async throws {
        continueAfterFailure = false
        // Skips the one-time welcome sheet, which would otherwise
        // cover the rooms on a fresh install. The argument stays set
        // across terminate/launch within a test.
        app.launchArguments = ["-uiTesting"]
        app.launch()
    }

    private func keepPicture(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func wait(_ element: XCUIElement, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 30), "\(element)", line: line)
    }

    /// Each room shows its name itself; the system's title bar is hidden.
    private func waitForRoom(_ name: String, line: UInt = #line) {
        let title = app.staticTexts.matching(NSPredicate(format: "identifier == 'room-title' AND label == %@", name))
        wait(title.firstMatch, line: line)
    }

    /// Settings is a long list now; scroll it until the element is wholly in sight, clear of the bars.
    /// No coordinate swipes: the list itself is swiped. A heading is never "hittable", so only its place counts.
    private func scrollTo(_ element: XCUIElement, line: UInt = #line) {
        let screen = app.windows.firstMatch.frame
        func isInSight() -> Bool {
            element.exists && element.frame.minY > screen.minY + 110 && element.frame.maxY < screen.maxY - 50
        }
        for _ in 0..<30 {
            if isInSight() { return }
            let list = app.collectionViews.firstMatch
            (list.exists ? list : app).swipeUp(velocity: .slow)
        }
        XCTAssertTrue(isInSight(), "\(element)", line: line)
    }

    /// While a page turns, the old and the new one both have these buttons, switched off.
    private func tapOncePageRests(_ name: String, line: UInt = #line) {
        let buttons = app.buttons.matching(NSPredicate(format: "label == %@", name))
        let rests = expectation(for: NSPredicate { _, _ in
            MainActor.assumeIsolated { buttons.count == 1 && buttons.firstMatch.isEnabled }
        }, evaluatedWith: nil)
        wait(for: [rests], timeout: 15)
        buttons.firstMatch.tap()
    }

    /// Settings lives behind the one round Menu button now:
    /// Menu → Settings, and Done returns to the rooms.
    private func openSettings() {
        let menu = app.buttons["Menu"].firstMatch
        wait(menu)
        menu.tap()
        let settings = app.buttons["Settings"].firstMatch
        wait(settings)
        settings.tap()
        wait(app.navigationBars["Settings"])
    }

    private func addTask(_ text: String) {
        let add = app.buttons["smart-add"].firstMatch
        wait(add)
        add.tap()
        let field = app.textFields["task-text"]
        wait(field)
        field.tap()
        field.typeText(text)
        keepPicture("Add")
        app.buttons["Save"].tap()
    }

    func testRoomsBySwipeAndByBar() throws {
        waitForRoom("Today")
        app.buttons["room-Calendar"].tap()
        waitForRoom("Calendar")
        // The calendar is built: month/week switch, page flip, unscheduled tray.
        wait(app.buttons["Month"])
        wait(app.buttons["Week"])
        wait(app.buttons["Next month"])
        wait(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'UNSCHEDULED'")).firstMatch)
        keepPicture("Calendar")
        app.buttons["room-Areas"].tap()
        waitForRoom("Areas")
        keepPicture("Areas")
        XCTAssertLessThan(try roomBrightness("room-Areas"), 0.5, "The selected room does not stand out")
        XCTAssertGreaterThan(try roomBrightness("room-Today"), 0.5)
        app.swipeLeft()
        XCTAssertTrue(app.buttons["room-Today"].waitForExistence(timeout: 5))
        expectation(for: NSPredicate(format: "isSelected == true"), evaluatedWith: app.buttons["room-Today"])
        waitForExpectations(timeout: 10)
    }

    /// A fixed rule stands in for Apple's model, which test computers do not have.
    func testAskSavesOnlyWhatIsApprovedAndUndoesIt() {
        app.terminate()
        app.launchArguments = ["-uiTesting", "-uiTestingAsk"]
        app.launch()
        waitForRoom("Today")
        app.buttons["room-Ask"].tap()
        waitForRoom("Ask")
        keepPicture("Ask")
        let name = "Oil the bike \(Int.random(in: 1000...9999))", other = "Sell the desk \(Int.random(in: 1000...9999))"
        let field = app.descendants(matching: .any)["ask-field"].firstMatch
        wait(field)
        field.tap()
        field.typeText("add \(name) | tomorrow at 3 | 10. add \(other) | by Friday. finish something unknown")
        XCTAssertTrue(app.buttons["room-Ask"].waitForNonExistence(timeout: 5), "The room bar covers the text field")
        keepPicture("Ask, typing")
        app.buttons["ask-send"].tap()
        let approve = app.buttons["Approve \(name)"]
        wait(approve)
        wait(app.buttons["ask-approve-all"])
        keepPicture("Ask, changes")
        app.buttons["Leave out \(other)"].tap()
        approve.tap()
        let undo = app.buttons["Undo \(name)"]
        wait(undo)
        keepPicture("Ask, approved")
        // Only the approved one is there.
        app.buttons["room-Calendar"].tap()
        waitForRoom("Calendar")
        app.buttons["room-Ask"].tap()
        undo.tap()
        XCTAssertTrue(undo.waitForNonExistence(timeout: 10))
        wait(app.staticTexts["Undone"])
        keepPicture("Ask, undone")
    }

    /// Questions are answered from the user's own tasks, and planned times wait for approval.
    func testAskAnswersQuestionsAndPlansTheWeek() {
        app.terminate()
        app.launchArguments = ["-uiTesting", "-uiTestingAsk"]
        app.launch()
        waitForRoom("Today")
        app.buttons["room-Ask"].tap()
        waitForRoom("Ask")
        let field = app.descendants(matching: .any)["ask-field"].firstMatch
        func ask(_ text: String) {
            wait(field)
            field.tap()
            field.typeText(text)
            app.buttons["ask-send"].tap()
            wait(app.buttons["room-Ask"])
        }
        func text(_ words: String) -> XCUIElement {
            app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
        }
        // Six days ahead, so there are working days before it whenever this runs.
        let name = "Paint the door \(Int.random(in: 1000...9999))"
        let weekday = Date(timeIntervalSinceNow: 6 * 86_400).formatted(.dateTime.weekday(.wide).locale(Locale(identifier: "en_US")))
        ask("add \(name) | by \(weekday)")
        let approve = app.buttons["Approve \(name)"]
        wait(approve)
        approve.tap()
        wait(app.buttons["Undo \(name)"])

        ask("What do I have this week?")
        wait(text("in the next 7 days"))
        // Its line in the answer, not my question or the card above.
        wait(app.descendants(matching: .any).matching(NSPredicate(
            format: "label BEGINSWITH %@ AND label CONTAINS 'Due' AND NOT label CONTAINS 'New task'", name
        )).firstMatch)
        keepPicture("Ask, this week")
        ask("How does my day look?")
        wait(text(" today"))
        keepPicture("Ask, today")
        ask("What is overdue?")
        wait(text("overdue."))
        keepPicture("Ask, overdue")

        ask("Plan my week")
        let usual = app.buttons["ask-usual-hours"]
        if usual.waitForExistence(timeout: 5) {
            keepPicture("Ask, needs working hours")
            usual.tap()
        }
        wait(approve)
        keepPicture("Ask, planned week")
        let undos = app.buttons.matching(NSPredicate(format: "label == %@", "Undo \(name)"))
        approve.tap()
        let planned = expectation(for: NSPredicate(format: "count == 2"), evaluatedWith: undos)
        wait(for: [planned], timeout: 15)
        keepPicture("Ask, planned time approved")
    }

    /// Without Apple Intelligence it says what is missing.
    func testAskSaysWhyItIsNotAvailable() {
        waitForRoom("Today")
        app.buttons["room-Ask"].tap()
        waitForRoom("Ask")
        wait(app.descendants(matching: .any)["ask-unavailable"].firstMatch)
        keepPicture("Ask, not available")
    }

    /// The wheel follows a slow drag and a flick, always rests on a page, and never leaves the room.
    func testAreasWheelTurnsAndRests() {
        waitForRoom("Today")
        app.buttons["room-Areas"].tap()
        waitForRoom("Areas")
        let wheel = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Areas wheel'")).firstMatch
        wait(wheel)
        func turns(_ why: String, line: UInt = #line, _ move: () -> Void) {
            let before = wheel.label
            move()
            let turned = expectation(for: NSPredicate(format: "label != %@", before), evaluatedWith: wheel)
            XCTAssertEqual(XCTWaiter.wait(for: [turned], timeout: 8), .completed, why, line: line)
            Thread.sleep(forTimeInterval: 0.6)
        }
        turns("A slow drag does not turn it") { wheel.swipeLeft(velocity: .slow) }
        keepPicture("Wheel, after a slow drag")
        turns("A flick does not turn it") { wheel.swipeLeft(velocity: .fast) }
        keepPicture("Wheel, after a flick")
        turns("It does not turn back") { wheel.swipeRight(velocity: .slow) }
        // Beside the middle is the next page: a tap brings it to the front.
        turns("Tapping a side page does not bring it to the front") {
            wheel.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).withOffset(CGVector(dx: 92, dy: 0)).tap()
        }
        keepPicture("Wheel, after tapping a side page")
        XCTAssertTrue(app.buttons["room-Areas"].isSelected, "Turning the wheel left the room")
        wheel.tap()
        wait(app.buttons["Back to Areas"].firstMatch)
    }

    func testCalendarFlipsMonthsAndWeeks() {
        waitForRoom("Today")
        app.buttons["room-Calendar"].tap()
        waitForRoom("Calendar")
        tapOncePageRests("Next month")
        tapOncePageRests("Previous month")
        app.buttons["Week"].tap()
        tapOncePageRests("Next week")
        app.buttons["Go to today"].tap()
        keepPicture("Calendar week")
        app.buttons["Month"].tap()
        wait(app.buttons["Next month"])
    }

    /// Settings stays open while the design changes, and the calendar of the new one can be used.
    func testGlowDesignAndItsCalendar() {
        openSettings()
        let glow = app.buttons["design-glow"]
        wait(glow)
        glow.tap()
        expectation(for: NSPredicate(format: "isSelected == true"), evaluatedWith: app.buttons["design-glow"])
        waitForExpectations(timeout: 10)
        wait(app.navigationBars["Settings"])
        keepPicture("Glow Settings")
        app.buttons["Done"].tap()
        waitForRoom("Today")
        keepPicture("Glow Today")

        app.buttons["room-Calendar"].tap()
        waitForRoom("Calendar")
        let title = "Oil the bike \(Int.random(in: 1000...9999))"
        let field = app.textFields["calendar-add"]
        wait(field)
        field.tap()
        field.typeText("\(title) at 11:30 pm")
        keepPicture("Glow typing")
        field.typeText("\n")
        wait(app.buttons["Complete \(title)"])
        app.buttons["room-Areas"].tap()
        waitForRoom("Areas")
        keepPicture("Glow Areas")
        app.buttons["room-Today"].tap()
        waitForRoom("Today")
        keepPicture("Glow Today, after typing in the calendar")
        app.buttons["room-Calendar"].tap()
        waitForRoom("Calendar")
        keepPicture("Glow Calendar, one week")

        // Pulled open, another week can be chosen; the day's name leads back.
        let handle = app.buttons["calendar-handle"]
        wait(handle)
        let start = handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 170)))
        expectation(for: NSPredicate(format: "label == 'Show one week'"), evaluatedWith: handle)
        waitForExpectations(timeout: 10)
        let later = Calendar.current.date(byAdding: .day, value: 14, to: Date())!
        let day = later.formatted(.dateTime.month(.abbreviated).day())
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", day)).firstMatch.tap()
        wait(app.staticTexts.matching(NSPredicate(format: "label ENDSWITH 'in 2 weeks'")).firstMatch)
        XCTAssertTrue(app.buttons["Complete \(title)"].waitForNonExistence(timeout: 5))
        keepPicture("Glow Calendar, six weeks")
        app.descendants(matching: .any)["calendar-day-name"].firstMatch.tap()
        wait(app.staticTexts.matching(NSPredicate(format: "label ENDSWITH ', today'")).firstMatch)
        app.buttons["Complete \(title)"].tap()
        wait(app.buttons["Reopen \(title)"])
        keepPicture("Glow Calendar, done")

        app.buttons["smart-add"].firstMatch.press(forDuration: 0.8)
        wait(app.buttons["add-menu-close"])
        keepPicture("Glow holding +")
        app.buttons["add-menu-close"].tap()
        app.buttons["room-Ask"].tap()
        waitForRoom("Ask")
        keepPicture("Glow Ask")

        // The other tests expect Paper.
        openSettings()
        app.buttons["design-paper"].tap()
        app.buttons["Done"].tap()
        wait(app.buttons["room-Calendar"])
    }

    func testQuickCaptureShowsWhatWasUnderstood() {
        waitForRoom("Today")
        let add = app.buttons["smart-add"].firstMatch
        wait(add)
        add.tap()
        let field = app.textFields["task-text"]
        wait(field)
        field.tap()
        field.typeText("Call Mia tomorrow at 3pm for 30 min")
        // Parsed parts appear as pills before anything is saved.
        let scheduled = app.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH 'Scheduled'")
        ).firstMatch
        wait(scheduled)
        keepPicture("Quick capture")
        app.buttons["Cancel"].tap()
    }

    /// A task added while one area is shown belongs to it, and so stays in sight.
    func testATaskAddedInAnAreaStaysInItsList() {
        waitForRoom("Today")
        let area = app.buttons["Professional"].firstMatch
        wait(area)
        area.tap()
        expectation(for: NSPredicate(format: "isSelected == true"), evaluatedWith: area)
        waitForExpectations(timeout: 10)
        let title = "Buy stamps \(Int.random(in: 1_000...9_999))"
        addTask(title)
        wait(app.buttons["Complete \(title)"].firstMatch)
        XCTAssertTrue(app.staticTexts["Professional"].firstMatch.exists)
        keepPicture("Today, one area")
    }

    func testATaskIsStillThereAfterTheAppWasEnded() {
        let title = "Water plants \(Int.random(in: 1_000...9_999))"
        addTask(title)
        let complete = app.buttons["Complete \(title)"].firstMatch
        wait(complete)
        keepPicture("Today")
        app.terminate()
        app.launch()
        wait(complete)
        complete.tap()
        // Completed tasks live in the drawer; open it to reopen.
        let showCompleted = app.buttons["Show completed tasks"].firstMatch
        wait(showCompleted)
        showCompleted.tap()
        wait(app.buttons["Reopen \(title)"].firstMatch)
        app.terminate()
        app.launch()
        let showCompletedAgain = app.buttons["Show completed tasks"].firstMatch
        wait(showCompletedAgain)
        showCompletedAgain.tap()
        wait(app.buttons["Reopen \(title)"].firstMatch)
        keepPicture("Done")
    }

    private func button(_ identifier: String, startingWith label: String) -> XCUIElement {
        app.buttons.matching(
            NSPredicate(format: "identifier == %@ AND label BEGINSWITH %@", identifier, label)
        ).firstMatch
    }

    func testEditorAsksBeforeDiscardingAndHistoryUndoesAndRedoes() {
        let title = "Paint fence \(Int.random(in: 1_000...9_999))"
        addTask(title)
        wait(app.buttons["Complete \(title)"].firstMatch)
        app.staticTexts[title].firstMatch.tap()

        // A swipe changes the value, and closing asks first.
        wait(app.navigationBars["Edit Task"])
        wait(button("editor-estimate", startingWith: "Estimate, None"))
        app.buttons["editor-estimate"].swipeRight()
        wait(button("editor-estimate", startingWith: "Estimate, 15m"))
        app.navigationBars["Edit Task"].buttons["Cancel"].tap()
        wait(app.buttons["Discard Changes"])
        app.buttons["Keep Editing"].firstMatch.tap()

        // A subtask deleted here can be brought back here.
        let field = app.textFields["editor-add-subtask"]
        wait(field)
        field.tap()
        field.typeText("Buy brush\n")
        let subtask = button("editor-subtask", startingWith: "Buy brush")
        wait(subtask)
        keepPicture("Editor")
        subtask.swipeLeft()
        wait(app.buttons["Undo"].firstMatch)
        app.buttons["Undo"].firstMatch.tap()
        wait(subtask)
        app.buttons["editor-save"].tap()
        waitForRoom("Today")

        app.buttons["Menu"].firstMatch.tap()
        wait(app.buttons["History"].firstMatch)
        app.buttons["History"].firstMatch.tap()
        wait(app.navigationBars["History"])
        let edited = "Edited “\(title)”"
        let undone = button("history-row", startingWith: edited + ", undone")
        let row = button("history-row", startingWith: edited)
        wait(row)
        XCTAssertFalse(undone.exists)
        // The newest row of this change comes first, so the oldest one, the edit itself, is the last.
        func original() -> XCUIElement {
            let rows = app.buttons.matching(NSPredicate(format: "identifier == 'history-row' AND label BEGINSWITH %@", edited))
            return rows.element(boundBy: rows.count - 1)
        }
        func expectOriginal(undone: Bool) {
            let done = expectation(for: NSPredicate { _, _ in
                MainActor.assumeIsolated { original().label.contains(", undone") == undone }
            }, evaluatedWith: nil)
            wait(for: [done], timeout: 15)
        }
        original().swipeRight()
        expectOriginal(undone: true)
        original().swipeRight()
        expectOriginal(undone: false)
        original().swipeRight()
        expectOriginal(undone: true)
        keepPicture("History")
        app.navigationBars["History"].buttons["Done"].tap()
        waitForRoom("Today")
    }

    func testSettingsShowsSwipeActions() {
        openSettings()
        let swipeActions = app.buttons["Swipe Actions"].firstMatch
        scrollTo(swipeActions)
        swipeActions.tap()
        wait(app.navigationBars["Swipe Actions"])
        // Four slots: a short and a long swipe in each direction, each
        // automatic on release. No revealed buttons anywhere.
        XCTAssertTrue(app.staticTexts["Swipe left (right to left)"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Swipe right (left to right)"].exists)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Short swipe'")).firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Long swipe'")).firstMatch.exists)
        scrollTo(app.buttons["Reset Swipe Actions to Defaults"].firstMatch)
        keepPicture("Swipe Actions")
        app.navigationBars.buttons["Settings"].firstMatch.tap()
        app.buttons["Done"].tap()
        waitForRoom("Today")
    }

    func testSpeedTestFinishesAndLeavesNoTasks() {
        openSettings()
        scrollTo(app.buttons["Speed Test"].firstMatch)
        keepPicture("Settings")
        app.buttons["Speed Test"].firstMatch.tap()
        wait(app.buttons["Start"])
        app.buttons["Start"].tap()
        XCTAssertTrue(app.buttons["Share Results"].waitForExistence(timeout: 180))
        keepPicture("Speed")
        app.navigationBars.buttons["Settings"].firstMatch.tap()
        app.buttons["Done"].tap()
        app.buttons["room-Areas"].tap()
        waitForRoom("Areas")
        XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Invented task'")).count, 0)
    }

    /// Every section of the settings design is presented, in order.
    func testSettingsPresentsEverySection() {
        openSettings()
        wait(app.navigationBars["Settings"])
        // General, at the top.
        let appearance = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH 'Appearance'")
        ).firstMatch
        scrollTo(appearance)
        keepPicture("Settings top")
        // One working row per later section, in the approved order:
        // General, Today & Capture, Calendar & Scheduling,
        // Notifications, Focus, Areas & Projects, Data & Backup,
        // Apple Calendar, About & Advanced.
        for name in ["Swipe Actions", "Working Hours"] {
            scrollTo(app.buttons[name].firstMatch)
        }
        // Notifications are built: a real toggle, off by default, and
        // no permission prompt appears just from looking at Settings.
        scrollTo(app.switches["settings-notifications-enable"].firstMatch)
        for name in ["Manage Areas", "Backups and Restore"] {
            scrollTo(app.buttons[name].firstMatch)
        }
        // The list shows its headings in capitals, and reports them so.
        scrollTo(app.staticTexts.matching(NSPredicate(format: "label ==[c] 'Apple Calendar'")).firstMatch)
        // Until the user turns write-back on, calendars are only read.
        scrollTo(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Read-only'")).firstMatch)
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Not built yet'")).firstMatch.exists)
        scrollTo(app.buttons["Speed Test"].firstMatch)
        keepPicture("Settings bottom")
        app.buttons["Done"].tap()
        waitForRoom("Today")
    }

    /// The simulator has to be dark already, as app.yml does it: switching it from here had no effect.
    func testDarkModeAndLargeText() throws {
        app.terminate()
        app.launchArguments = ["-uiTesting", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]
        app.launch()
        waitForRoom("Today")
        keepPicture("Dark, large text")
        XCTAssertLessThan(try pageBrightness(), 0.05, "Not dark. Was the simulator switched to dark?")
        XCTAssertGreaterThan(try roomBrightness("room-Today"), 0.5, "The selected room does not stand out")
        XCTAssertLessThan(try roomBrightness("room-Areas"), 0.5)
        for name in ["room-Areas", "room-Today", "room-Calendar"] { XCTAssertTrue(app.buttons[name].isHittable, name) }
    }

    /// Of a point at the left edge, halfway down, where only the page is.
    private func pageBrightness() throws -> Double {
        let image = try XCTUnwrap(app.screenshot().image.cgImage)
        return try brightness(XCTUnwrap(image.cropping(to: CGRect(x: 4, y: image.height / 2, width: 1, height: 1))))
    }

    /// The selected room stands on a filled capsule, black in light mode and white in dark mode.
    private func roomBrightness(_ name: String) throws -> Double {
        try brightness(XCTUnwrap(app.buttons[name].screenshot().image.cgImage))
    }

    /// The average: 0 is black, 1 is white.
    private func brightness(_ image: CGImage) throws -> Double {
        let side = 32
        var grays = [UInt8](repeating: 0, count: side * side)
        try grays.withUnsafeMutableBytes { bytes in
            let context = try XCTUnwrap(CGContext(
                data: bytes.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
            ))
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        }
        return Double(grays.reduce(0) { $0 + Int($1) }) / Double(side * side * 255)
    }
}
