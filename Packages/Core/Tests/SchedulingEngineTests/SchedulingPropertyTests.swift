import XCTest
@testable import Domain
@testable import SchedulingEngine

/// Invariants on random schedules, in time zones chosen for their awkward clock changes.
final class SchedulingPropertyTests: XCTestCase {
    private struct SeededGenerator: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state ^ (state >> 29)
        }
    }

    private let zones = ["UTC", "America/New_York", "Australia/Lord_Howe", "America/Santiago", "Asia/Kolkata"]

    private func calendar(_ zone: String) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone)!
        return calendar
    }

    func testSlotsAndSuggestionsRespectEveryConstraint() throws {
        for seed in 0..<300 {
            var random = SeededGenerator(state: UInt64(seed) &* 7_919 &+ 1)
            let zone = zones[seed % zones.count]
            let engine = SchedulingEngine(calendar: calendar(zone))
            // Any week of 2026, so clock changes are included.
            let start = Date(timeIntervalSince1970: 1_767_225_600 + Double(Int.random(in: 0...358 * 24, using: &random)) * 3_600)
            let range = DateInterval(start: start, duration: 7 * 86_400)
            let rules = try Weekday.allCases.map { weekday in
                let first = Int.random(in: 0...1_439, using: &random)
                return try WorkingHoursRule(
                    weekday: weekday, isWorkingDay: Int.random(in: 0..<4, using: &random) > 0,
                    startMinutes: first, endMinutes: Int.random(in: (first + 1)...1_440, using: &random)
                )
            }
            func interval() -> DateInterval {
                DateInterval(
                    start: start.addingTimeInterval(Double(Int.random(in: -600...10_080, using: &random)) * 60),
                    duration: Double(Int.random(in: 1...900, using: &random)) * 60
                )
            }
            let events = try (0..<6).map { index in
                let when = interval()
                return try CalendarEventSnapshot(
                    calendarSourceID: UUID(), provider: .appleEventKit, title: "E",
                    startDate: when.start, endDate: when.end, isBusy: index > 0
                )
            }
            let blocks = try (0..<4).map { index in
                let when = interval()
                return try ScheduledWorkBlock(
                    title: "B", startDate: when.start, endDate: when.end, deletedAt: index == 0 ? start : nil
                )
            }

            let windows = engine.workingWindows(within: range, rules: rules)
            let busy = try engine.busyIntervals(within: range, events: events, workBlocks: blocks)
            let free = try engine.availableSlots(within: range, workingHours: rules, events: events, workBlocks: blocks)
            for list in [windows, busy, free] {
                for (earlier, later) in zip(list, list.dropFirst()) {
                    XCTAssertLessThanOrEqual(earlier.end, later.start, "seed \(seed) \(zone)")
                }
                XCTAssertTrue(list.allSatisfy { $0.start >= range.start && $0.end <= range.end })
            }

            // Every sampled minute is free exactly when it is inside working hours and not busy.
            func covers(_ list: [DateInterval], _ date: Date) -> Bool { list.contains { $0.start <= date && date < $0.end } }
            for _ in 0..<200 {
                let sample = start.addingTimeInterval(Double(Int.random(in: 0..<10_080, using: &random)) * 60 + 30)
                XCTAssertEqual(covers(free, sample), covers(windows, sample) && !covers(busy, sample), "seed \(seed) \(zone) \(sample)")
            }

            let duration = Double(Int.random(in: 5...180, using: &random)) * 60
            let suggestions = try engine.suggestSlots(
                duration: duration, within: range, workingHours: rules, events: events, workBlocks: blocks, maxSuggestions: 8
            )
            XCTAssertLessThanOrEqual(suggestions.count, 8)
            XCTAssertEqual(suggestions.isEmpty, !free.contains { $0.duration >= duration })
            for suggestion in suggestions {
                XCTAssertEqual(suggestion.interval.duration, duration, accuracy: 0.001)
                XCTAssertTrue(free.contains { $0.start <= suggestion.interval.start && suggestion.interval.end <= $0.end })
                XCTAssertTrue(try engine.conflicts(for: suggestion.interval, events: events, workBlocks: blocks).isEmpty)
            }
        }
    }

    func testWorkingHoursKeepWallClockTimesAllYear() throws {
        for zone in zones {
            let calendar = calendar(zone)
            let engine = SchedulingEngine(calendar: calendar)
            let year = DateInterval(
                start: calendar.date(from: DateComponents(year: 2026, month: 1, day: 1))!,
                end: calendar.date(from: DateComponents(year: 2027, month: 1, day: 1))!
            )
            let windows = engine.workingWindows(within: year, rules: WorkingHoursRule.defaultMondayToFriday)
            XCTAssertEqual(windows.count, 261, zone)
            for window in windows {
                XCTAssertEqual(calendar.component(.hour, from: window.start), 9, zone)
                XCTAssertEqual(calendar.component(.hour, from: window.end), 17, zone)
                XCTAssertFalse([1, 7].contains(calendar.component(.weekday, from: window.start)), zone)
            }
        }
    }
}
