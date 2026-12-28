import Foundation
import Domain
import Application

/// What Ask answers to a question. Everything in it is read from the
/// user's data by fixed rules; no model writes any of it.
struct AskAnswer {
    struct Line: Identifiable {
        let id: String
        let title: String
        /// The time of day, or since when it is overdue.
        let detail: String?
        let symbol: String
        var isDone = false
    }

    struct Section: Identifiable {
        let id: String
        let title: String?
        var lines: [Line]
        var more = 0
    }

    var text: String
    var sections: [Section] = []
    var proposals: [AssistantProposal] = []
    /// Offers the usual working hours, as the calendar does.
    var needsWorkingHours = false
}

extension AppModel {
    func assistantAnswer(_ question: AssistantQuestion) -> AskAnswer {
        switch question {
        case .show(let days): show(days)
        case .overdue: showOverdue()
        case .plan(let days): plan(days)
        case .free(let days, let minutes): free(days, minutes)
        case .find(let words): find(words)
        }
    }

    // MARK: One thing

    private func find(_ words: String) -> AskAnswer {
        var lines: [(day: LocalDay?, line: AskAnswer.Line)] = []
        func isFound(_ title: String) -> Bool { AssistantQuestion.isFound(words, in: title) }
        func text(_ start: Date, _ isAllDay: Bool) -> String {
            isAllDay ? LocalDay(containing: start, in: .current).shortText
                : start.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute())
        }
        for row in openTasks where isFound(row.task.title) {
            let start = row.nextBlock?.startDate
            lines.append((
                start.map { LocalDay(containing: $0, in: .current) } ?? row.task.plannedDay ?? row.task.deadline?.day,
                .init(
                    id: "task-\(row.id)", title: row.task.title,
                    detail: start.map { text($0, false) } ?? row.task.plannedDay?.shortText
                        ?? row.task.deadline.map { "Due \($0.day.shortText)" } ?? "No day",
                    symbol: "circle"
                )
            ))
        }
        for block in workBlocks where block.taskID == nil && block.endDate > now.date && isFound(block.title) {
            lines.append((
                LocalDay(containing: block.startDate, in: .current),
                .init(id: "block-\(block.id)", title: block.title, detail: text(block.startDate, block.isAllDaySpan), symbol: "calendar")
            ))
        }
        for day in all(todayDay...todayDay.adding(days: 60)) {
            for event in appleEvents(on: day) where isFound(event.title) && !lines.contains(where: { $0.line.id == "apple-\(event.id)" }) {
                lines.append((day, .init(id: "apple-\(event.id)", title: event.title, detail: text(event.start, event.isAllDay), symbol: "calendar")))
            }
        }
        guard !lines.isEmpty else { return AskAnswer(text: "I found nothing open or coming up called “\(words)”.") }
        let sorted = lines.sorted { ($0.day?.daysSinceEpoch ?? .max) < ($1.day?.daysSinceEpoch ?? .max) }.map(\.line)
        return AskAnswer(
            text: sorted.count == 1 ? "Here it is:" : "I found \(sorted.count):",
            sections: [.init(id: "found", title: nil, lines: Array(sorted.prefix(12)), more: max(0, sorted.count - 12))]
        )
    }

    // MARK: Free time

    private func free(_ days: ClosedRange<LocalDay>, _ minutes: Int) -> AskAnswer {
        guard workingHours.contains(where: \.isWorkingDay) else { return withoutWorkingHours }
        let schedule = schedule(around: days, duration: TimeInterval(minutes * 60))
        var sections: [AskAnswer.Section] = []
        for day in all(days) {
            guard let slots = try? schedule.free(on: day, at: now), !slots.isEmpty else { continue }
            sections.append(.init(id: "\(day.daysSinceEpoch)", title: name(day), lines: slots.prefix(6).enumerated().map { index, slot in
                .init(id: "\(day.daysSinceEpoch)-\(index)", title: slot.start.rangeText(to: slot.end), detail: durationText(slot.duration), symbol: "clock")
            }))
        }
        let place = days.lowerBound == days.upperBound ? name(days.lowerBound, inSentence: true) : period(days)
        return AskAnswer(
            text: sections.isEmpty ? "You have no free time of \(durationText(TimeInterval(minutes * 60))) in your working hours \(place)."
                : "In your working hours you are free:",
            sections: sections
        )
    }

    private var withoutWorkingHours: AskAnswer {
        AskAnswer(
            text: "I need your working hours to find free time. You can change them in Settings, under Working Hours.",
            needsWorkingHours: workingHours.isEmpty
        )
    }

    // MARK: A day or a week

    private func show(_ days: ClosedRange<LocalDay>) -> AskAnswer {
        let isOneDay = days.lowerBound == days.upperBound
        var sections: [AskAnswer.Section] = []
        var total = 0, done = 0
        for day in all(days) {
            let items = dayItems(on: day).filter { item in
                if case .occurrence(let occurrence) = item { !occurrence.isPaused } else { true }
            }
            guard !items.isEmpty else { continue }
            total += items.count
            done += items.count(where: \.isCompleted)
            let sorted = items.filter { !$0.isCompleted } + items.filter(\.isCompleted)
            let shown = isOneDay ? 20 : 8
            sections.append(AskAnswer.Section(
                id: "\(day.daysSinceEpoch)", title: isOneDay ? nil : name(day),
                lines: sorted.prefix(shown).map { line($0, on: day) }, more: max(0, items.count - shown)
            ))
        }
        let place = isOneDay ? (days.lowerBound == todayDay ? "today" : name(days.lowerBound, inSentence: true)) : period(days)
        var sentences = [total == 0 ? "There is nothing \(place)." : "\(things(total)) \(place)" + (done > 0 ? ", \(done) done." : ".")]
        if days.contains(todayDay), let today {
            if !today.overdue.isEmpty { sentences.append("\(tasks(today.overdue.count)) overdue.") }
            if isOneDay, let free = today.workload.free, abs(free) >= 60 {
                sentences.append(free > 0
                    ? "You have about \(durationText(free)) free in your working hours."
                    : "It is about \(durationText(-free)) more than your working hours have left.")
            }
        }
        return AskAnswer(text: sentences.joined(separator: " "), sections: sections)
    }

    private func line(_ item: DayItem, on day: LocalDay) -> AskAnswer.Line {
        func time(_ date: Date) -> String {
            LocalDay(containing: date, in: .current) == day ? date.formatted(date: .omitted, time: .shortened) : "All day"
        }
        switch item {
        case .task(let row):
            var detail: String?
            if let deadline = row.task.deadline, deadline.day == day {
                if case .moment(let date) = deadline.due { detail = "Due \(time(date))" } else { detail = "Due" }
            }
            return .init(id: item.id, title: row.task.title, detail: detail, symbol: "circle", isDone: item.isCompleted)
        case .timedTask(let row, let block):
            return .init(
                id: item.id, title: row.task.title, detail: block.isAllDaySpan ? "All day" : time(block.startDate),
                symbol: "circle", isDone: item.isCompleted
            )
        case .block(let block):
            return .init(id: item.id, title: block.title, detail: block.isAllDaySpan ? "All day" : time(block.startDate), symbol: "calendar")
        case .event(let event):
            var detail = "All day"
            if case .timed(let start, _) = event.timing { detail = time(start) }
            return .init(id: item.id, title: event.title, detail: detail, symbol: "calendar")
        case .occurrence(let occurrence):
            return .init(
                id: item.id, title: occurrence.title, detail: time(occurrence.effectiveDate), symbol: "repeat", isDone: item.isCompleted
            )
        case .appleEvent(let event):
            return .init(id: item.id, title: event.title, detail: event.isAllDay ? "All day" : time(event.start), symbol: "calendar")
        }
    }

    // MARK: Overdue

    private func showOverdue() -> AskAnswer {
        let overdue = today?.overdue ?? []
        guard !overdue.isEmpty else { return AskAnswer(text: "Nothing is overdue.") }
        let lines = overdue.map { item in
            switch item {
            case .task(let row):
                AskAnswer.Line(
                    id: "task-\(row.id)", title: row.task.title,
                    detail: row.task.deadline.map { "Due \($0.day.shortText)" } ?? row.task.plannedDay?.shortText, symbol: "circle"
                )
            case .occurrence(let row):
                AskAnswer.Line(
                    id: "\(row.owner.id)-\(row.occurrence.id.originalDay)", title: row.title,
                    detail: LocalDay(containing: row.occurrence.effectiveDate, in: .current).shortText, symbol: "repeat"
                )
            }
        }
        return AskAnswer(
            text: "\(tasks(overdue.count)) overdue. Say “Plan my week” and I will look for a time.",
            sections: [.init(id: "overdue", title: nil, lines: Array(lines.prefix(20)), more: max(0, lines.count - 20))]
        )
    }

    // MARK: Planning

    private func plan(_ days: ClosedRange<LocalDay>) -> AskAnswer {
        guard workingHours.contains(where: \.isWorkingDay) else { return withoutWorkingHours }
        let schedule = schedule(around: days, duration: assistantDuration)
        guard let result = try? schedule.plan(openTasks, days, at: now) else {
            return AskAnswer(text: "Something in your calendar has no valid time, so I could not look for free time.")
        }
        let isOneDay = days.lowerBound == days.upperBound
        let place = isOneDay ? name(days.lowerBound, inSentence: true) : period(days)
        var lines: [String] = []
        if !result.proposals.isEmpty {
            lines.append(result.proposals.count == 1
                ? "I found a time for one task \(place):" : "I found times for \(result.proposals.count) tasks \(place):")
        } else if result.withoutRoom.isEmpty {
            lines.append("Nothing needs a time \(place).")
        } else {
            lines.append("I found no free time \(place).")
        }
        if !result.withoutRoom.isEmpty {
            let names = result.withoutRoom.prefix(3).map { "“\($0)”" }.joined(separator: ", ")
            let rest = result.withoutRoom.count - 3
            lines.append("No room in your working hours for \(names)\(rest > 0 ? " and \(rest) more" : "").")
        }
        if result.more > 0 { lines.append("\(result.more) more are left. Ask again when these are saved.") }
        if result.waiting > 0 { lines.append("\(result.waiting) left out, because of open subtasks or a task that comes first.") }
        if result.withoutDay > 0 { lines.append("\(result.withoutDay) without a day or deadline, so I left \(result.withoutDay == 1 ? "it" : "them") alone.") }
        return AskAnswer(text: lines.joined(separator: "\n\n"), proposals: result.proposals)
    }

    private func schedule(around days: ClosedRange<LocalDay>, duration: TimeInterval) -> AssistantSchedule {
        let around = all(days.lowerBound.adding(days: -1)...days.upperBound.adding(days: 1))
        var busy: [DateInterval] = []
        for day in around {
            busy += occurrences(on: day).filter { !$0.isCompleted && !$0.isPaused }.map {
                DateInterval(start: $0.effectiveDate, duration: max(0, $0.estimatedDuration ?? assistantDuration))
            }
            busy += appleEvents(on: day).filter { !$0.isAllDay && $0.end >= $0.start }.map { DateInterval(start: $0.start, end: $0.end) }
        }
        return AssistantSchedule(
            workingHours: workingHours, events: events, workBlocks: workBlocks, busy: busy,
            buffer: TimeInterval(AppSettings.bufferMinutes * 60), duration: duration
        )
    }

    // MARK: Words

    private func all(_ days: ClosedRange<LocalDay>) -> [LocalDay] {
        (0...days.upperBound.daysSinceEpoch - days.lowerBound.daysSinceEpoch).map { days.lowerBound.adding(days: $0) }
    }

    private func name(_ day: LocalDay, inSentence: Bool = false) -> String {
        switch day.daysSinceEpoch - todayDay.daysSinceEpoch {
        case 0: inSentence ? "today" : "Today"
        case 1: inSentence ? "tomorrow" : "Tomorrow"
        default: (inSentence ? "on " : "") + day.start(in: .current).formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
        }
    }

    private func period(_ days: ClosedRange<LocalDay>) -> String {
        days.lowerBound == todayDay ? "in the next 7 days" : "next week"
    }

    private func things(_ count: Int) -> String { count == 1 ? "One thing" : "\(count) things" }
    private func tasks(_ count: Int) -> String { count == 1 ? "One task is" : "\(count) tasks are" }
}
