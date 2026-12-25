import XCTest
@testable import Domain
@testable import RecurrenceEngine

/// Deterministic generator, so a failing case can be reproduced from its seed.
struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}

/// Compares the engine with a deliberately naive day-by-day model, and checks invariants on random rules.
final class RecurrencePropertyTests: XCTestCase {
    private static let zones = [
        "UTC", "America/New_York", "Europe/London", "Asia/Kolkata", "Australia/Lord_Howe", "America/Santiago"
    ].map { TimeZone(identifier: $0)! }

    private struct Case {
        var rule: RecurrenceRule
        var start: LocalDateTime
        var timeZone: TimeZone
        var firstWeekday: Weekday
        var engine: RecurrenceEngine {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = timeZone
            return RecurrenceEngine(calendar: calendar, firstWeekday: firstWeekday)
        }
    }

    private func randomCase(_ random: inout SeededGenerator) throws -> Case {
        let frequency = RecurrenceFrequency.allCases.filter { $0 != .custom }.randomElement(using: &random)!
        let day = LocalDay(daysSinceEpoch: Int.random(in: 19_000...21_500, using: &random))!
        let timeZone = Self.zones.randomElement(using: &random)!
        var rule = RecurrenceRule(frequency: frequency, interval: Int.random(in: 1...4, using: &random))
        if frequency == .selectedWeekdays {
            rule.weekdays = Set(Weekday.allCases.shuffled(using: &random).prefix(Int.random(in: 1...7, using: &random)))
        }
        if Bool.random(using: &random) { rule.occurrenceLimit = Int.random(in: 1...40, using: &random) }
        if Bool.random(using: &random) { rule.anchorDayOfMonth = Int.random(in: 1...31, using: &random) }
        if [.monthly, .quarterly, .yearly].contains(frequency), Bool.random(using: &random) {
            rule.anchorDayOfMonth = nil
            let weekday = MonthlyPosition.weekday(
                WeekdayOrdinal.allCases.randomElement(using: &random)!, Weekday.allCases.randomElement(using: &random)!
            )
            rule.monthlyPosition = [weekday, .lastDay, .lastBusinessDay].randomElement(using: &random)!
        }
        if Int.random(in: 0..<4, using: &random) == 0 {
            let last = day.adding(days: Int.random(in: 0...600, using: &random))
            rule.end = Bool.random(using: &random) ? .onDay(last) : .legacyInstant(last.start(in: timeZone))
        }
        return Case(
            rule: rule,
            start: try LocalDateTime(day: day, hour: Int.random(in: 0...23, using: &random), minute: 30),
            timeZone: timeZone,
            firstWeekday: Bool.random(using: &random) ? .monday : .sunday
        )
    }

    /// Decides one day by looking at its neighbors, unlike `MonthlyPosition`, which computes it from the month's ends.
    private func matches(_ position: MonthlyPosition, _ day: LocalDay) -> Bool {
        func laterDaysInMonth() -> [LocalDay] { Array((1...31).lazy.map(day.adding(days:)).prefix { $0.month == day.month }) }
        switch position {
        case .lastDay: return laterDaysInMonth().isEmpty
        case .lastBusinessDay:
            let weekend: Set<Weekday> = [.saturday, .sunday]
            return !weekend.contains(day.weekday) && laterDaysInMonth().allSatisfy { weekend.contains($0.weekday) }
        case .weekday(.last, let weekday):
            return day.weekday == weekday && !laterDaysInMonth().contains { $0.weekday == weekday }
        case .weekday(let ordinal, let weekday):
            guard day.weekday == weekday else { return false }
            let count = (0..<day.day).filter { day.adding(days: -$0).weekday == weekday }.count
            return [.first, .second, .third, .fourth].firstIndex(of: ordinal) == count - 1
        }
    }

    /// Tests every day against the rule's definition. Shares no arithmetic with `OccurrenceSequence`.
    private func modelDays(_ test: Case, count: Int) -> [LocalDay] {
        let rule = test.rule
        let start = test.start.day
        func weekStart(_ day: LocalDay) -> LocalDay {
            var day = day
            while day.weekday != test.firstWeekday { day = day.adding(days: -1) }
            return day
        }
        var found: [LocalDay] = []
        for offset in 0..<count {
            let day = start.adding(days: offset)
            let months = (day.year - start.year) * 12 + day.month - start.month
            let anchor = min(rule.anchorDayOfMonth ?? start.day, LocalDay.daysInMonth(day.month, year: day.year))
            let isAnchor = rule.monthlyPosition.map { self.matches($0, day) } ?? (day.day == anchor)
            let matches: Bool
            switch rule.frequency {
            case .daily, .everyXDays: matches = offset % rule.interval == 0
            case .weekly: matches = offset % (7 * rule.interval) == 0
            case .monthly: matches = months % rule.interval == 0 && isAnchor
            case .quarterly: matches = months % (3 * rule.interval) == 0 && isAnchor
            case .yearly: matches = months % (12 * rule.interval) == 0 && isAnchor
            case .selectedWeekdays:
                let weeks = (weekStart(day).daysSinceEpoch - weekStart(start).daysSinceEpoch) / 7
                matches = weeks % rule.interval == 0 && rule.weekdays!.contains(day.weekday)
            case .custom: matches = false
            }
            if matches { found.append(day) }
        }
        if let limit = rule.occurrenceLimit { found = Array(found.prefix(limit)) }
        switch rule.end {
        case .onDay(let last): found.removeAll { $0 > last }
        case .legacyInstant(let end): found.removeAll { test.start.on($0).date(in: test.timeZone) > end }
        case nil: break
        }
        return found
    }

    func testMatchesNaiveModelIncludingExceptions() throws {
        for seed in 0..<600 {
            var random = SeededGenerator(state: UInt64(seed))
            let test = try randomCase(&random)
            let all = modelDays(test, count: 1_500)
            let owner = UUID()

            var exceptions: [RecurrenceException] = []
            var expected: [(day: LocalDay, date: Date)] = []
            for day in all {
                switch Int.random(in: 0..<8, using: &random) {
                case 0:
                    exceptions.recordSkip(ownerID: owner, originalDay: day)
                case 1:
                    let target = try LocalDateTime(
                        day: day.adding(days: Int.random(in: -20...20, using: &random)), hour: 15
                    )
                    exceptions.recordReschedule(ownerID: owner, originalDay: day, to: target)
                    expected.append((day, target.date(in: test.timeZone)))
                default:
                    expected.append((day, test.start.on(day).date(in: test.timeZone)))
                }
            }
            // Keep clear of the model's horizon, beyond which moves cannot be known.
            let lower = test.start.day.adding(days: Int.random(in: -30...700, using: &random)).start(in: test.timeZone)
            let window = DateInterval(start: lower, duration: Double(Int.random(in: 0...600, using: &random)) * 86_400)
            let expectedInWindow = expected.filter { window.contains($0.date) }
                .sorted { ($0.date, $0.day) < ($1.date, $1.day) }

            let actual = try test.engine.occurrences(
                for: test.rule, start: test.start, within: window, ownerID: owner, exceptions: exceptions
            )
            XCTAssertEqual(actual.map(\.id.originalDay), expectedInWindow.map(\.day), "seed \(seed) \(test)")
            XCTAssertEqual(actual.map(\.effectiveDate), expectedInWindow.map(\.date), "seed \(seed) \(test)")
            XCTAssertEqual(Set(actual.map(\.id)).count, actual.count, "seed \(seed): duplicate identity")
        }
    }

    func testAdjacentWindowsTogetherEqualOneLargeWindow() throws {
        for seed in 1_000..<1_200 {
            var random = SeededGenerator(state: UInt64(seed))
            let test = try randomCase(&random)
            let first = test.start.day.adding(days: -3)
            let whole = DateInterval(start: first.start(in: test.timeZone), duration: 400 * 86_400)
            // Completions without identity must also resolve the same way in any window.
            let history = (0..<60).map { _ in
                whole.start.addingTimeInterval(Double.random(in: 0...(400 * 86_400), using: &random))
            }
            func query(_ range: DateInterval) throws -> [RecurrenceOccurrence] {
                try test.engine.occurrences(
                    for: test.rule, start: test.start, within: range, completionHistory: history
                )
            }
            var pieces: [RecurrenceOccurrence] = []
            var cursor = whole.start
            while cursor < whole.end {
                // Windows include both ends, so leave a gap smaller than the one-second resolution of a start time.
                let next = min(whole.end, cursor.addingTimeInterval(Double(Int.random(in: 1...900, using: &random)) * 3_600))
                pieces += try query(DateInterval(start: cursor, end: next == whole.end ? next : next.addingTimeInterval(-0.5)))
                cursor = next
            }
            XCTAssertEqual(pieces, try query(whole), "seed \(seed) \(test)")
        }
    }

    func testStreakMatchesNaiveCount() throws {
        for seed in 2_000..<2_200 {
            var random = SeededGenerator(state: UInt64(seed))
            let test = try randomCase(&random)
            var routine = try Routine(title: "R", recurrenceRule: test.rule, start: test.start)
            let days = modelDays(test, count: 900)
            let today = test.start.day.adding(days: Int.random(in: 0...899, using: &random))
            var expected = 0
            for day in days where day <= today {
                switch Int.random(in: 0..<30, using: &random) {
                case 0: if day < today { expected = 0 }
                case 1: routine.exceptions.recordSkip(ownerID: routine.id, originalDay: day)
                default:
                    routine.exceptions.recordCompletion(ownerID: routine.id, originalDay: day, at: Date())
                    expected += 1
                }
            }
            let noon = try LocalDateTime(day: today, hour: 12).date(in: test.timeZone)
            XCTAssertEqual(try test.engine.currentStreak(for: routine, asOf: noon), expected, "seed \(seed) \(test)")
        }
    }

    // MARK: - Schedule changes, pauses and operations

    /// What the user did to one day, and which version applied at the time.
    private struct Action {
        var versionID: UUID
        var isSkipped = false
        var isCompleted = false
        var target: LocalDateTime?
    }

    /// Lives through half a year of random actions, then compares every occurrence and the streak with plain rules.
    ///
    /// In three parts, so that they can run at the same time.
    func testHistoryMatchesNaiveModelPart1() throws { try checkHistories(seeds: 5_000..<5_100) }
    func testHistoryMatchesNaiveModelPart2() throws { try checkHistories(seeds: 5_100..<5_200) }
    func testHistoryMatchesNaiveModelPart3() throws { try checkHistories(seeds: 5_200..<5_300) }

    private func checkHistories(seeds: Range<Int>) throws {
        var seen: [String: Int] = [:]
        for seed in seeds {
            var random = SeededGenerator(state: UInt64(seed))
            var first = try randomCase(&random)
            first.rule.end = nil
            let firstLimit = first.rule.occurrenceLimit
            var routine = try Routine(title: "R", recurrenceRule: first.rule, start: first.start)
            let now = Date(timeIntervalSince1970: 0)
            var cases: [UUID: Case] = [routine.id: first]
            var versions: [(id: UUID, from: LocalDay, days: Set<LocalDay>)] = []
            func days(_ test: Case) -> Set<LocalDay> {
                var test = test
                test.rule.occurrenceLimit = nil
                return Set(modelDays(test, count: 280))
            }
            versions = [(routine.id, first.start.day, days(first))]
            var pauses: [(first: LocalDay, last: LocalDay?)] = []
            var actions: [LocalDay: Action] = [:]
            var series = [(first: routine.id, limit: firstLimit)]
            func current(_ day: LocalDay) -> (id: UUID, from: LocalDay, days: Set<LocalDay>)? { versions.last { $0.from <= day } }
            /// Whether an earlier version keeps this day.
            func isKept(_ action: Action, by index: Int) -> Bool {
                let next = index + 1 < versions.count ? versions[index + 1].from : nil
                return action.isCompleted || (!action.isSkipped && action.target.map { target in next.map { target.day < $0 } ?? true } ?? false)
            }
            func isPaused(_ day: LocalDay) -> Bool { pauses.contains { $0.first <= day && ($0.last.map { day <= $0 } ?? true) } }
            /// The days each version really has: walks through every series, spending its limit one occurrence at a time.
            /// Open days on a pause cost nothing. Completed ones are kept even when nothing is left.
            func allowedDays() -> [UUID: Set<LocalDay>] {
                var result: [UUID: Set<LocalDay>] = [:]
                var taken: Set<LocalDay> = []
                var left: Int?
                for (index, version) in versions.enumerated() {
                    if let begun = series.first(where: { $0.first == version.id }) { left = begun.limit }
                    let next = index + 1 < versions.count ? versions[index + 1].from : nil
                    func isInEffect(_ day: LocalDay) -> Bool { next.map { day < $0 } ?? true }
                    var allowed = version.days.filter { $0 >= version.from }.sorted().filter { !(isInEffect($0) && taken.contains($0)) }
                    var used = 0
                    var kept: [LocalDay] = []
                    var usedHere = 0
                    allowed = allowed.filter { day in
                        let action = isInEffect(day) || actions[day]?.versionID == version.id ? actions[day] : nil
                        let done = action?.isCompleted ?? false
                        guard done || left.map({ used < $0 }) ?? true else { return false }
                        let costs = done || action?.isSkipped ?? false || !isPaused(action?.target?.day ?? day)
                        if costs { used += 1 }
                        let isKeptHere = !isInEffect(day) && action.map { isKept($0, by: index) } ?? false
                        if isKeptHere { kept.append(day) }
                        if costs, isInEffect(day) || isKeptHere { usedHere += 1 }
                        return true
                    }
                    result[version.id] = Set(allowed)
                    left = left.map { max(0, $0 - usedHere) }
                    taken.formUnion(kept)
                }
                return result
            }
            typealias Expected = (day: LocalDay, date: LocalDateTime, version: UUID, done: Bool, paused: Bool)
            /// Occurrences in date order, progress of each series and the streak, straight from the documented rules.
            func model(on today: LocalDay) -> (occurrences: [Expected], progress: [[Int]], streak: Int) {
                var found: [Expected] = []
                let allowed = allowedDays()
                var progress: [UUID: [Int]] = [:]
                for offset in 0...230 {
                    let day = first.start.day.adding(days: offset)
                    let action = actions[day]
                    var version = current(day)
                    if let action, let own = versions.firstIndex(where: { $0.id == action.versionID }), isKept(action, by: own) {
                        version = versions[own]
                    }
                    guard let version, allowed[version.id]!.contains(day) else { continue }
                    let date = action?.target ?? cases[version.id]!.start.on(day)
                    let done = action?.isCompleted ?? false
                    let isSkipped = action?.isSkipped ?? false
                    let kind = done ? 0 : isSkipped ? 1 : date.day >= today ? nil : isPaused(date.day) ? 3 : 2
                    if let kind {
                        let position = versions.firstIndex { $0.id == version.id }!
                        let owner = versions[...position].last { item in series.contains { $0.first == item.id } }!.id
                        progress[owner, default: [0, 0, 0, 0]][kind] += 1
                    }
                    if isSkipped || (isPaused(date.day) && !done) { continue }
                    found.append((day, date, version.id, done, isPaused(date.day)))
                }
                found.sort { ($0.date.date(in: first.timeZone), $0.day) < ($1.date.date(in: first.timeZone), $1.day) }
                var streak = 0
                for item in found where item.date.day <= today {
                    if item.done { streak += 1 } else if item.date.day < today { streak = 0 }
                }
                return (found, series.map { item in
                    let counts = progress[item.first] ?? [0, 0, 0, 0]
                    return counts + [item.limit ?? -1, item.limit.map { max(0, $0 - counts[0] - counts[1] - counts[2]) } ?? -1]
                }, streak)
            }
            func numbers(_ progress: [SeriesProgress]) -> [[Int]] {
                progress.map { [$0.completed, $0.skipped, $0.missed, $0.paused, $0.occurrenceLimit ?? -1, $0.remaining ?? -1] }
            }
            /// Does one thing to one day. A past day needs a correction, and so does moving something to one.
            func act(
                _ day: LocalDay, _ days: [LocalDay], _ action: Action?, today: LocalDay,
                normally: (inout Routine) throws -> Void, afterwards: (inout Routine) throws -> ActivityLogEntry
            ) throws {
                let old = actions[day], before = routine
                guard days.min()! < today else {
                    XCTAssertThrowsError(try { _ = try afterwards(&routine) }(), "seed \(seed)")
                    XCTAssertEqual(routine, before)
                    try normally(&routine)
                    actions[day] = action
                    return
                }
                XCTAssertThrowsError(try normally(&routine), "seed \(seed)")
                XCTAssertEqual(routine, before)
                let used = model(on: today).progress
                actions[day] = action
                let expected = model(on: today)
                let noon = try LocalDateTime(day: today, hour: 12).date(in: first.timeZone)
                let isOverLimit = zip(used, expected.progress).contains { old, new in
                    new[4] >= 0 && new[0...2].reduce(0, +) > max(new[4], old[0...2].reduce(0, +))
                }
                if isOverLimit {
                    XCTAssertThrowsError(try first.engine.proposeCorrection(of: routine, asOf: noon, afterwards), "seed \(seed)")
                    actions[day] = old
                    seen["over limit", default: 0] += 1
                    return
                }
                let proposal = try first.engine.proposeCorrection(of: routine, asOf: noon, afterwards)
                XCTAssertEqual(routine, before, "a proposal changes nothing")
                XCTAssertEqual(numbers(proposal.preview.after.series), expected.progress, "seed \(seed)")
                XCTAssertEqual(proposal.preview.after.streak, expected.streak, "seed \(seed)")
                XCTAssertEqual(proposal.item.exceptions.filter { $0.originalDay != day }, before.exceptions.filter { $0.originalDay != day })
                routine = proposal.item
                seen["correction", default: 0] += 1
            }

            var today = first.start.day
            let lastDay = today.adding(days: 180)
            while today < lastDay {
                today = today.adding(days: 1)
                // Mostly do what is due today, sometimes something else within a few days.
                for day in [today, today.adding(days: Int.random(in: -6...6, using: &random))] {
                    guard let version = current(day), Int.random(in: 0..<10, using: &random) > 0 else { continue }
                    let before = routine
                    let effective = actions[day]?.target?.day ?? day
                    if let action = actions[day], Int.random(in: 0..<4, using: &random) == 0 {
                        let staysMoved = action.target != nil && (action.isCompleted || action.isSkipped)
                        try act(
                            day, staysMoved ? [effective] : [effective, day],
                            staysMoved ? Action(versionID: action.versionID, target: action.target) : nil, today: today,
                            normally: { try $0.undoOccurrence(on: day, today: today, at: now) },
                            afterwards: { try $0.confirmPastUndo(on: day, today: today, at: now) }
                        )
                        seen["undo", default: 0] += 1
                    } else if let action = actions[day], action.isCompleted || action.isSkipped {
                        XCTAssertThrowsError(try routine.skipOccurrence(on: day, today: day, at: now))
                        XCTAssertThrowsError(try routine.moveOccurrence(on: day, to: first.start, today: first.start.day, at: now))
                        XCTAssertEqual(routine, before)
                    } else if version.days.contains(day),
                              series.allSatisfy({ $0.limit == nil }) || allowedDays()[version.id]!.contains(day) {
                        var action = actions[day] ?? Action(versionID: version.id)
                        // A moved occurrence now belongs to the version in effect, unless it was moved to before its own ended.
                        let next = versions.firstIndex { $0.id == action.versionID }.map { versions.dropFirst($0 + 1).first?.from }
                        if let next, let target = action.target, next.map({ target.day < $0 }) ?? true {} else { action.versionID = version.id }
                        switch Int.random(in: 0..<12, using: &random) {
                        case 0 where isPaused(effective):
                            XCTAssertThrowsError(try routine.skipOccurrence(on: day, today: min(today, effective), at: now)) {
                                XCTAssertEqual($0 as? DomainError, .occurrencePaused(originalDay: day))
                            }
                            XCTAssertEqual(routine, before)
                            seen["skip on a pause", default: 0] += 1
                        case 0:
                            action.isSkipped = true
                            try act(
                                day, [effective], action, today: today,
                                normally: { try $0.skipOccurrence(on: day, today: today, at: now) },
                                afterwards: { try $0.confirmPastSkip(on: day, today: today, at: now) }
                            )
                        case 1, 2:
                            let target = try LocalDateTime(day: day.adding(days: Int.random(in: -9...9, using: &random)), hour: 15)
                            action.target = target
                            try act(
                                day, [effective, target.day], action, today: today,
                                normally: { try $0.moveOccurrence(on: day, to: target, today: today, at: now) },
                                afterwards: { try $0.confirmPastMove(on: day, to: target, today: today, at: now) }
                            )
                        default:
                            action.isCompleted = true
                            try act(
                                day, [effective], action, today: today,
                                normally: { try $0.completeOccurrence(on: day, today: today, at: now) },
                                afterwards: { try $0.confirmPastCompletion(on: day, completedAt: now, today: today, at: now) }
                            )
                        }
                    }
                }
                // More often while another change is planned, to test conflicts between the two.
                let isPlanned = versions.last!.from > today && Int.random(in: 0..<4, using: &random) == 0
                switch isPlanned ? 0 : Int.random(in: 0..<60, using: &random) {
                case 0, 1: // Change the schedule, or stop it.
                    let from = today.adding(days: Int.random(in: 0...5, using: &random))
                    let removed = versions.filter { $0.from >= from && $0.from > today }
                    let completedLater = actions.values.contains { action in
                        action.isCompleted && removed.contains { $0.id == action.versionID }
                    }
                    var test = try randomCase(&random)
                    test.rule.end = nil
                    let restarts = Int.random(in: 0..<3, using: &random) == 0
                    if !restarts { test.rule.occurrenceLimit = nil }
                    test.start = test.start.on(from.adding(days: Int.random(in: 0...3, using: &random)))
                    test.timeZone = first.timeZone
                    test.firstWeekday = first.firstWeekday
                    let stops = Int.random(in: 0..<4, using: &random) == 0
                    let before = routine
                    func change(replacing: Bool) throws {
                        if restarts, !stops {
                            try routine.startNewSeries(
                                with: test.rule, start: test.start, effectiveFrom: from, today: today,
                                replacingUpcoming: replacing, at: now
                            )
                        } else if stops {
                            try routine.stopRepeating(from: from, today: today, at: now)
                        } else {
                            try routine.changeSchedule(
                                to: test.rule, start: test.start, effectiveFrom: from, today: today,
                                replacingUpcoming: replacing, at: now
                            )
                        }
                    }
                    let remaining = versions.filter { version in !removed.contains { $0.id == version.id } }
                    if stops, versions.indices.allSatisfy({ index in
                        cases[versions[index].id] == nil || (index + 1 < versions.count && versions[index + 1].from <= from)
                    }) {
                        XCTAssertThrowsError(try change(replacing: true), "seed \(seed)")
                        XCTAssertEqual(routine, before)
                    } else if completedLater {
                        XCTAssertThrowsError(try change(replacing: true), "seed \(seed)")
                        XCTAssertEqual(routine, before, "a failed change must change nothing")
                        seen["refused", default: 0] += 1
                    } else {
                        if !stops, !removed.isEmpty {
                            XCTAssertThrowsError(try change(replacing: false), "seed \(seed)")
                            XCTAssertEqual(routine, before)
                        }
                        try change(replacing: true)
                        let id = routine.schedule!.versions.last!.id
                        // What was done today keeps the old schedule for today.
                        let isDone = actions.contains { $1.isCompleted && ($0 == today || $1.target?.day == today) }
                        let begins = !stops && from == today && isDone ? today.adding(days: 1) : from
                        versions = remaining + [(id, begins, stops ? [] : days(test))]
                        series.removeAll { planned in removed.contains { $0.id == planned.first } }
                        if restarts, !stops {
                            series.append((id, test.rule.occurrenceLimit))
                            seen["restart", default: 0] += 1
                        }
                        if begins != from { seen["tomorrow", default: 0] += 1 }
                        cases[id] = stops ? nil : test
                        seen[stops ? "stop" : "change", default: 0] += 1
                    }
                case 2, 3: // Pause or resume.
                    if isPaused(today) {
                        try routine.resume(on: today, today: today, at: now)
                        let index = pauses.firstIndex { $0.first <= today && ($0.last.map { today <= $0 } ?? true) }!
                        if pauses[index].first == today { pauses.remove(at: index) } else { pauses[index].last = today.adding(days: -1) }
                        seen["resume", default: 0] += 1
                    } else {
                        let last = Bool.random(using: &random) ? today.adding(days: Int.random(in: 0...20, using: &random)) : nil
                        try routine.pause(from: today, through: last, today: today, at: now)
                        pauses.append((today, last))
                        seen["pause", default: 0] += 1
                    }
                case 7, 8: // Give a pause other days afterwards.
                    guard let index = pauses.indices.randomElement(using: &random) else { break }
                    let day = today.adding(days: -Int.random(in: 1...12, using: &random))
                    let last = Bool.random(using: &random) ? day.adding(days: Int.random(in: 0...15, using: &random)) : nil
                    let old = pauses[index], before = routine
                    let id = routine.pauses.first { $0.firstDay == old.first }!.id
                    let overlaps = pauses.indices.contains { other in
                        other != index && (last.map { pauses[other].first <= $0 } ?? true) && (pauses[other].last.map { day <= $0 } ?? true)
                    }
                    // Something before today must change.
                    let changes = (-400..<0).contains { offset in
                        let some = today.adding(days: offset)
                        return (some >= day && last.map { some <= $0 } ?? true) != (some >= old.first && old.last.map { some <= $0 } ?? true)
                    }
                    if overlaps || !changes {
                        XCTAssertThrowsError(try routine.confirmPastPauseChange(id, from: day, through: last, today: today, at: now))
                        XCTAssertEqual(routine, before)
                    } else {
                        _ = try routine.confirmPastPauseChange(id, from: day, through: last, today: today, at: now)
                        pauses[index] = (day, last)
                        seen["pause change", default: 0] += 1
                    }
                    XCTAssertEqual(routine.exceptions, before.exceptions, "records must not change")
                case 4, 5, 6: // Record a pause or its end afterwards.
                    let day = today.adding(days: -Int.random(in: 1...12, using: &random))
                    let before = routine
                    if let index = pauses.firstIndex(where: { $0.first <= day && ($0.last.map { day <= $0 } ?? true) }) {
                        XCTAssertThrowsError(try routine.resume(on: day, today: today, at: now))
                        _ = try routine.confirmPastResume(on: day, today: today, at: now)
                        if pauses[index].first == day { pauses.remove(at: index) } else { pauses[index].last = day.adding(days: -1) }
                        seen["past resume", default: 0] += 1
                    } else {
                        let last = Bool.random(using: &random) ? day.adding(days: Int.random(in: 0...8, using: &random)) : nil
                        let overlaps = pauses.contains { pause in
                            pause.first >= day && last.map { pause.first <= $0 } ?? true
                        }
                        XCTAssertThrowsError(try routine.pause(from: day, through: last, today: today, at: now))
                        if overlaps {
                            XCTAssertThrowsError(try routine.confirmPastPause(from: day, through: last, today: today, at: now))
                            XCTAssertEqual(routine, before)
                        } else {
                            _ = try routine.confirmPastPause(from: day, through: last, today: today, at: now)
                            pauses.append((day, last))
                            seen["past pause", default: 0] += 1
                        }
                    }
                    XCTAssertEqual(routine.exceptions, before.exceptions, "records must not change")
                default: break
                }
                XCTAssertNoThrow(try routine.validateForSaving(), "seed \(seed)")
            }

            let model = model(on: today)
            let expected = model.occurrences.filter {
                $0.date.day >= first.start.day && $0.date.day < lastDay.adding(days: 30)
            }

            // Also survives being saved and loaded.
            let loaded = try JSONDecoder().decode(Routine.self, from: JSONEncoder().encode(routine))
            XCTAssertEqual(loaded, routine)
            let window = DateInterval(
                start: first.start.day.start(in: first.timeZone),
                end: lastDay.adding(days: 30).start(in: first.timeZone).addingTimeInterval(-0.5)
            )
            let actual = try first.engine.occurrences(for: loaded, within: window)
            func text(_ day: LocalDay, _ date: Date, _ version: UUID?, _ done: Bool, _ paused: Bool) -> String {
                "\(day) \(date.timeIntervalSince1970) \(version?.uuidString ?? "-") \(done) \(paused)"
            }
            XCTAssertEqual(
                actual.map { text($0.id.originalDay, $0.effectiveDate, $0.scheduleVersionID, $0.isCompleted, $0.isPaused) },
                expected.map { text($0.day, $0.date.date(in: first.timeZone), $0.version, $0.done, $0.paused) }, "seed \(seed)"
            )
            let noon = try LocalDateTime(day: today, hour: 12).date(in: first.timeZone)
            XCTAssertEqual(numbers(try first.engine.seriesProgress(for: loaded, asOf: noon)), model.progress, "seed \(seed)")
            XCTAssertEqual(try first.engine.currentStreak(for: loaded, asOf: noon), model.streak, "seed \(seed)")
        }
        for kind in ["undo", "change", "stop", "refused", "pause", "resume", "restart", "tomorrow", "past pause", "past resume",
                     "pause change", "correction", "skip on a pause"] {
            XCTAssertGreaterThan(seen[kind, default: 0], 6, "\(kind) was hardly tested: \(seen)")
        }
        XCTAssertGreaterThan(seen["over limit", default: 0], 0, "never tested")
    }

    func testMonthlyPositionsInEveryMonthOfACentury() throws {
        let positions = [MonthlyPosition.lastDay, .lastBusinessDay]
            + WeekdayOrdinal.allCases.flatMap { ordinal in Weekday.allCases.map { MonthlyPosition.weekday(ordinal, $0) } }
        // Every month from 2000 to 2100, and the months around leap days at other century boundaries.
        let months = (2000...2100).flatMap { year in (1...12).map { (year, $0) } }
            + [1900, 2200, 2300, 2400].flatMap { year in [(year, 1), (year, 2), (year, 3), (year - 1, 12)] }
        for (year, month) in months {
            let days = try (1...LocalDay.daysInMonth(month, year: year)).map { try LocalDay(year: year, month: month, day: $0) }
            for position in positions {
                XCTAssertEqual([try position.day(inMonth: month, year: year)], days.filter { matches(position, $0) }, "\(position) \(year)-\(month)")
            }
        }
    }
}
