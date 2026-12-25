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
        let settings = app.buttons["Settings"].firstMatch
        wait(settings)
        settings.tap()
        wait(app.buttons["Speed Test"])
        keepPicture("Settings")
        app.buttons["Speed Test"].tap()
        wait(app.buttons["Start"])
        app.buttons["Start"].tap()
        XCTAssertTrue(app.staticTexts["Results"].waitForExistence(timeout: 180))
        keepPicture("Speed")
        app.navigationBars.buttons["Settings"].firstMatch.tap()
        app.buttons["Done"].tap()
        app.buttons["room-Areas"].tap()
        wait(app.navigationBars["Areas"])
        XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Invented task'")).count, 0)
    }

    func testDarkModeAndLargeText() {
        app.terminate()
        XCUIDevice.shared.appearance = .dark
        app.launchArguments = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]
        app.launch()
        wait(app.navigationBars["Today"])
        keepPicture("Dark, large text")
        for name in ["room-Areas", "room-Today", "room-Calendar"] { XCTAssertTrue(app.buttons[name].isHittable, name) }
        XCUIDevice.shared.appearance = .light
    }
}
