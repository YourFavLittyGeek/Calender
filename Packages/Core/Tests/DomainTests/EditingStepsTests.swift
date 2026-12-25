import XCTest
import Domain

final class EditingStepsTests: XCTestCase {
    func testATimedDeadlineKeepsItsTimeAcrossClockChanges() throws {
        for (zone, year, month, day) in [
            ("America/New_York", 2027, 3, 13), ("America/New_York", 2027, 11, 6),
            ("Europe/Berlin", 2027, 3, 27), ("Africa/Cairo", 2027, 4, 29), ("Asia/Tokyo", 2027, 3, 13)
        ] {
            let timeZone = try XCTUnwrap(TimeZone(identifier: zone))
            let start = try LocalDay(year: year, month: month, day: day)
            let deadline = Deadline.timed(on: start, hour: 17, isHard: false, in: timeZone)
            for days in -3...3 {
                let moved = deadline.moved(byDays: days, in: timeZone)
                guard case .moment(let date) = moved.due else { return XCTFail("no time") }
                XCTAssertEqual(LocalDateTime(date, in: timeZone), try LocalDateTime(day: start.adding(days: days), hour: 17), zone)
                XCTAssertFalse(moved.isHard)
            }
        }
    }

    func testAnAllDayDeadlineMovesByDays() throws {
        let day = try LocalDay(year: 2027, month: 2, day: 28)
        XCTAssertEqual(Deadline(due: .day(day)).moved(byDays: 1, in: .gmt).due, .day(day.adding(days: 1)))
    }

    func testEstimatesStepToTheNearestOfferedLength() {
        XCTAssertEqual(EstimateSteps.next(after: 25 * 60), 30 * 60)
        XCTAssertEqual(EstimateSteps.previous(before: 25 * 60), 15 * 60)
        XCTAssertEqual(EstimateSteps.previous(before: 240 * 60), 180 * 60)
        XCTAssertNil(EstimateSteps.next(after: 240 * 60))
        XCTAssertNil(EstimateSteps.previous(before: 5 * 60))
        var estimate: TimeInterval?
        for expected in EstimateSteps.all.map(Optional.init) + [nil] {
            estimate = EstimateSteps.next(after: estimate)
            XCTAssertEqual(estimate, expected)
        }
        for expected in EstimateSteps.all.reversed().map(Optional.init) + [nil] {
            estimate = EstimateSteps.previous(before: estimate)
            XCTAssertEqual(estimate, expected)
        }
    }
}
