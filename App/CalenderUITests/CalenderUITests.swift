import XCTest

@MainActor
final class CalenderUITests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() async throws {
        continueAfterFailure = false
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

    private func addTask(_ text: String) {
        let add = app.buttons["Add Task"].firstMatch
        wait(add)
        add.tap()
        let field = app.textFields["task-text"]
        wait(field)
        field.tap()
        field.typeText(text)
        keepPicture("Add")
        app.buttons["Save"].tap()
    }

    private func openFromMenu(_ name: String) {
        let menu = app.buttons["Menu"].firstMatch
        wait(menu)
        menu.tap()
        let item = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
        wait(item)
        item.tap()
        wait(app.navigationBars[name])
    }

    /// Creates a task, finds it, moves it to Trash, and brings it back, once with Undo and once from Trash.
    func testMenuSearchTrashAndUndo() {
        let title = "Pay rent \(Int.random(in: 1_000...9_999))"
        addTask(title + " @household")
        let actions = app.buttons["Actions for \(title)"].firstMatch
        wait(actions)
        openFromMenu("Search")
        app.textFields["search-text"].tap()
        app.textFields["search-text"].typeText(String(title.suffix(4)))
        wait(actions)
        XCTAssertTrue(app.staticTexts["Household"].firstMatch.exists)
        keepPicture("Search")
        app.buttons["Done"].firstMatch.tap()

        actions.tap()
        wait(app.buttons["Move to Trash"])
        keepPicture("Task menu")
        app.buttons["Move to Trash"].tap()
        wait(app.staticTexts["Moved to Trash"])
        keepPicture("Undo")
        app.buttons["Undo"].tap()
        wait(actions)

        actions.tap()
        wait(app.buttons["Move to Trash"])
        app.buttons["Move to Trash"].tap()
        openFromMenu("Trash")
        let restore = app.buttons["Restore \(title)"]
        wait(restore)
        keepPicture("Trash")
        restore.tap()
        XCTAssertTrue(restore.waitForNonExistence(timeout: 10))
        app.buttons["Done"].firstMatch.tap()
        wait(actions)

        for name in ["Inbox", "Archive"] {
            openFromMenu(name)
            keepPicture(name)
            app.buttons["Done"].firstMatch.tap()
        }
    }

    func testWorkingHoursAreKept() {
        openFromMenu("Settings")
        app.buttons["Working Hours"].tap()
        wait(app.switches["Monday"])
        keepPicture("Working hours")
        app.buttons["Save"].tap()
        wait(app.buttons["Speed Test"])
        app.buttons["Working Hours"].tap()
        wait(app.switches["Monday"])
        XCTAssertFalse(app.staticTexts["You have not set working hours yet. This is a suggestion until you save it."].exists)
    }

    func testRoomsBySwipeAndByBar() {
        wait(app.navigationBars["Today"])
        app.buttons["room-Calendar"].tap()
        wait(app.staticTexts["Not built yet"])
        keepPicture("Calendar")
        app.buttons["room-Areas"].tap()
        wait(app.navigationBars["Areas"])
        app.swipeLeft()
        XCTAssertTrue(app.buttons["room-Today"].waitForExistence(timeout: 5))
        expectation(for: NSPredicate(format: "isSelected == true"), evaluatedWith: app.buttons["room-Today"])
        waitForExpectations(timeout: 10)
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
        wait(app.buttons["Reopen \(title)"].firstMatch)
        app.terminate()
        app.launch()
        wait(app.buttons["Reopen \(title)"].firstMatch)
        keepPicture("Done")
    }

    func testSpeedTestFinishesAndLeavesNoTasks() {
        openFromMenu("Settings")
        wait(app.buttons["Speed Test"])
        keepPicture("Settings")
        app.buttons["Speed Test"].tap()
        wait(app.buttons["Start"])
        app.buttons["Start"].tap()
        XCTAssertTrue(app.buttons["Share Results"].waitForExistence(timeout: 180))
        keepPicture("Speed")
        app.navigationBars.buttons["Settings"].firstMatch.tap()
        app.buttons["Done"].tap()
        app.buttons["room-Areas"].tap()
        wait(app.navigationBars["Areas"])
        XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Invented task'")).count, 0)
    }

    /// The simulator has to be dark already, as app.yml does it: switching it from here had no effect.
    func testDarkModeAndLargeText() throws {
        app.terminate()
        app.launchArguments = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]
        app.launch()
        wait(app.navigationBars["Today"])
        keepPicture("Dark, large text")
        XCTAssertLessThan(try pageBrightness(), 0.05, "Not dark. Was the simulator switched to dark?")
        for name in ["room-Areas", "room-Today", "room-Calendar"] { XCTAssertTrue(app.buttons[name].isHittable, name) }
        openFromMenu("Settings")
        keepPicture("Settings, dark, large text")
    }

    /// Of a point at the left edge, halfway down, where only the page is: 0 is black, 1 is white.
    private func pageBrightness() throws -> Double {
        let image = try XCTUnwrap(app.screenshot().image.cgImage)
        let point = try XCTUnwrap(image.cropping(to: CGRect(x: 4, y: image.height / 2, width: 1, height: 1)))
        var gray: UInt8 = 255
        let context = try XCTUnwrap(CGContext(
            data: &gray, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 1,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
        ))
        context.draw(point, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return Double(gray) / 255
    }
}
