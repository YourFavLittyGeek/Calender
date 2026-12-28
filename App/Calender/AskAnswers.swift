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
        var detail: String?
        let symbol: String
        var isDone = false
        /// What a tap opens.
        var target: Target?
    }

    enum Target: Equatable {
        case task(UUID), day(LocalDay)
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
        case .show(let days, let part): show(days, part)
        case .overdue: showOverdue()
        case .plan(let days): plan(days)
        case .free(let days, let minutes, let part): free(days, minutes, part)
        case .isFree(let interval): isFree(interval)
        case .slot(let title, let days, let minutes, let part): slot(title, days, minutes, part)
        case .upcoming: upcoming()
        case .load(let days): load(days)
        case .find(let words, let days): find(words, days)
        case .summary(let days): summary(days)
        case .done(let days): done(days)
        case .conflicts(let days): conflicts(days)
        case .next: next()
        case .about(let name): about(name)
        case .list(let filter): list(filter)
        }
    }

    // MARK: Finding

    /// Titles first, then notes and tags. What is open or coming up comes before what is over.
    private func find(_ words: String, _ days: ClosedRange<LocalDay>?) -> AskAnswer {
        struct Hit {
            let day: LocalDay?
            let line: AskAnswer.Line
            var isOver = false
            var isInNotes = false
        }
        var hits: [Hit] = []
        func isFound(_ text: String) -> Bool { AssistantQuestion.isFound(words, in: text) }
        func text(_ start: Date, _ isAllDay: Bool) -> String {
            isAllDay ? LocalDay(containing: start, in: .current).shortText
                : start.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute())
        }
        for row in allTasks {
            let isTitle = isFound(row.task.title)
            guard isTitle || isFound(([row.task.notes] + row.task.tags).joined(separator: " ")) else { continue }
            if row.task.isCompleted {
                let day = row.task.completedAt.map { LocalDay(containing: $0, in: .current) }
                hits.append(Hit(
                    day: day, line: .init(
                        id: "task-\(row.id)", title: row.task.title, detail: day.map { "Done \($0.shortText)" } ?? "Done",
                        symbol: "circle", isDone: true, target: .task(row.id)
                    ), isOver: true, isInNotes: !isTitle
                ))
                continue
            }
            let start = row.nextBlock?.startDate
            hits.append(Hit(
                day: start.map { LocalDay(containing: $0, in: .current) } ?? row.task.plannedDay ?? row.task.deadline?.day,
                line: .init(
                    id: "task-\(row.id)", title: row.task.title, detail: start.map { text($0, false) } ?? when(row.task),
                    symbol: row.task.schedule == nil ? "circle" : "repeat", target: .task(row.id)
                ), isInNotes: !isTitle
            ))
        }
        for task in archivedTasks where isFound(task.title) {
            let day = task.completedAt.map { LocalDay(containing: $0, in: .current) }
            hits.append(Hit(
                day: day, line: .init(
                    id: "archive-\(task.id)", title: task.title, detail: day.map { "Done \($0.shortText)" } ?? "In the Archive",
                    symbol: "archivebox", isDone: task.isCompleted
                ), isOver: true
            ))
        }
        for block in workBlocks where block.taskID == nil && isFound(block.title) {
            let day = LocalDay(containing: block.startDate, in: .current)
            hits.append(Hit(
                day: day, line: .init(
                    id: "block-\(block.id)", title: block.title, detail: text(block.startDate, block.isAllDaySpan), symbol: "calendar", target: .day(day)
                ), isOver: block.endDate <= now.date
            ))
        }
        var seen: Set<String> = []
        for event in appleEvents.sorted(by: { $0.start < $1.start }) where isFound(event.title + " " + (event.location ?? "")) && seen.insert(event.id).inserted {
            let day = LocalDay(containing: event.start, in: .current)
            hits.append(Hit(
                day: day, line: .init(id: "apple-\(event.id)", title: event.title, detail: text(event.start, event.isAllDay), symbol: "calendar", target: .day(day)),
                isOver: event.end <= now.date
            ))
        }
        for routine in routines where isFound(routine.title) {
            let next = occurrenceRows.first { $0.owner == routine.recordID && !$0.isCompleted && !$0.isPaused && $0.effectiveDate >= now.date }
            let day = next.map { LocalDay(containing: $0.effectiveDate, in: .current) }
            hits.append(Hit(
                day: day, line: .init(
                    id: "routine-\(routine.id)", title: routine.title, detail: next.map { "Next \(text($0.effectiveDate, false))" } ?? "Routine",
                    symbol: "repeat", target: day.map { .day($0) }
                )
            ))
        }
        for project in projects where isFound(project.title) {
            hits.append(Hit(day: nil, line: .init(
                id: "project-\(project.id)", title: project.title, detail: "Project, \(percent(progress(of: project)))", symbol: "folder"
            )))
        }
        if let days { hits = hits.filter { $0.day.map(days.contains) ?? false } }
        let place = days.map { " " + span($0) } ?? ""
        // "Dentist appointment" may just be called "Dentist".
        let short = words.split(separator: " ").filter { !["appointment", "appointments", "meeting", "meetings"].contains($0) }.joined(separator: " ")
        if hits.isEmpty, !short.isEmpty, short != words { return find(short, days) }
        guard !hits.isEmpty else { return AskAnswer(text: "I found nothing called “\(words)”\(place).") }
        /// What is over: the latest first.
        let open = hits.filter { !$0.isOver }.sorted {
            $0.isInNotes != $1.isInNotes ? !$0.isInNotes : ($0.day?.daysSinceEpoch ?? .max) < ($1.day?.daysSinceEpoch ?? .max)
        }
        let over = hits.filter(\.isOver).sorted { ($0.day?.daysSinceEpoch ?? 0) > ($1.day?.daysSinceEpoch ?? 0) }
        return AskAnswer(
            text: hits.count == 1 ? "Here it is:" : "I found \(hits.count)\(place):",
            sections: [
                section("found", over.isEmpty ? nil : "Open and coming up", open.map(\.line), 12),
                section("over", "Done and past", over.map(\.line), 8)
            ].compactMap { $0 }
        )
    }

    // MARK: Lists

    private func list(_ filter: AssistantFilter) -> AskAnswer {
        var rows = openTasks
        var kind: [String] = []
        if let priority = filter.priority {
            // "Important" means high or more.
            rows = rows.filter { priority == .high ? $0.task.priority >= .high : $0.task.priority == priority }
            kind.append("with \(priority) priority" + (priority == .high ? " or more" : ""))
        }
        if let place = filter.place {
            rows = rows.filter { self.place(of: $0.task, is: place) }
            kind.append("in “\(place)”")
        }
        if let tag = filter.tag {
            let wanted = TaskItem.normalizedTag(tag) ?? tag
            rows = rows.filter { $0.task.tags.contains(wanted) }
            kind.append("tagged “\(tag)”")
        }
        if filter.isWithoutDay {
            rows = rows.filter { $0.nextBlock == nil && $0.task.plannedDay == nil && $0.task.deadline == nil && $0.task.schedule == nil }
            kind.append("without a day")
        }
        if filter.isWaiting {
            rows = rows.filter { !$0.waitingFor.isEmpty }
            kind.append("waiting for another task")
        }
        if let due = filter.due {
            rows = rows.filter { $0.task.deadline.map { due.contains($0.day) } ?? false }
            kind.append("due \(span(due))")
        }
        let name = kind.isEmpty ? "" : " " + kind.joined(separator: " ")
        guard !rows.isEmpty else { return AskAnswer(text: "You have no open tasks\(name).") }
        let order = Dictionary(uniqueKeysWithValues: AssistantNext.order(rows, at: now).enumerated().map { ($1.row.id, $0) })
        let sorted = rows.enumerated().sorted { one, other in
            let ranks = (order[one.element.id] ?? .max, order[other.element.id] ?? .max)
            return ranks.0 != ranks.1 ? ranks.0 < ranks.1 : one.offset < other.offset
        }.map(\.element)
        let lines = sorted.map { row in
            filter.isWaiting ? taskLine(row, "For “\(row.waitingFor[0].title)”") : taskLine(row)
        }
        return AskAnswer(
            text: rows.count == 1 ? "You have one open task\(name):" : "You have \(rows.count) open tasks\(name):",
            sections: [section("list", nil, lines, 20)].compactMap { $0 }
        )
    }

    private func place(of task: TaskItem, is name: String) -> Bool {
        let own = project(task.projectID)
        return own?.title == name || (category(task.categoryID) ?? category(own?.categoryID))?.name == name
    }

    // MARK: What to do now

    private func next() -> AskAnswer {
        let ranked = AssistantNext.order(openTasks, at: now)
        let agenda = assistantAgenda
        var sentences: [String] = []
        let current = agenda.overlaps(DateInterval(start: now.date, duration: 1)).first
        if let current { sentences.append("“\(current.title)” is on until \(clock(current.interval.end)).") }
        if let coming = agenda.items.first(where: { $0.interval.start > now.date }), LocalDay(containing: coming.interval.start, in: .current) == todayDay {
            let left = coming.interval.start.timeIntervalSince(now.date)
            sentences.append(current == nil && left >= 60
                ? "You have \(durationText(left)) until “\(coming.title)” at \(clock(coming.interval.start))."
                : "Next is “\(coming.title)” at \(clock(coming.interval.start)).")
        }
        guard let first = ranked.first else {
            sentences.append("No open task is ready to start.")
            return AskAnswer(text: sentences.joined(separator: " "))
        }
        sentences.append("I would \(first.reason == .now ? "go on" : "start") with “\(first.row.task.title)”: \(reason(first.reason, first.row.task)).")
        return AskAnswer(text: sentences.joined(separator: " "), sections: [
            section("next", ranked.count > 1 ? "After that" : nil, ranked.dropFirst().prefix(4).map { row, reason in
                taskLine(row, self.reason(reason, row.task, isShort: true))
            }, 4)
        ].compactMap { $0 })
    }

    private func reason(_ reason: AssistantNext.Reason, _ task: TaskItem, isShort: Bool = false) -> String {
        let text = switch reason {
        case .now: "it is planned for now"
        case .overdue: "it is overdue" + (task.deadline.map { " since \($0.day.shortText)" } ?? "")
        case .dueToday: "it is due today"
        case .wasPlanned(let day): "it was planned for \(day.shortText)"
        case .plannedToday: "it is planned for today"
        case .due(let day): "it is due \(name(day, inSentence: true))"
        case .important: "it has \(task.priority) priority"
        case .open: "it has no day yet"
        }
        guard isShort else { return text }
        let short = text.replacingOccurrences(of: "^it (is|was|has) ", with: "", options: .regularExpression)
        return short.prefix(1).uppercased() + short.dropFirst()
    }

    // MARK: Conflicts

    private func conflicts(_ days: ClosedRange<LocalDay>) -> AskAnswer {
        let found = conflictLines(days)
        let place = span(days)
        guard !found.isEmpty else { return AskAnswer(text: "Nothing overlaps \(place).") }
        return AskAnswer(
            text: found.count == 1 ? "Two things are at the same time \(place):" : "\(found.count) overlaps \(place):",
            sections: [section("conflicts", nil, found, 12)].compactMap { $0 }
        )
    }

    private func conflictLines(_ days: ClosedRange<LocalDay>) -> [AskAnswer.Line] {
        let from = max(days.lowerBound.start(in: .current), now.date), to = days.upperBound.adding(days: 1).start(in: .current)
        guard from < to else { return [] }
        return assistantAgenda.conflicts(in: DateInterval(start: from, end: to)).enumerated().map { index, pair in
            let start = max(pair.0.interval.start, pair.1.interval.start), day = LocalDay(containing: start, in: .current)
            let time = days.lowerBound == days.upperBound ? clock(start) : start.formatted(.dateTime.weekday(.abbreviated).day().hour().minute())
            return .init(
                id: "conflict-\(index)", title: "\(pair.0.title) and \(pair.1.title)", detail: time,
                symbol: "exclamationmark.triangle", target: .day(day)
            )
        }
    }

    // MARK: Looking back and ahead

    private struct Finished {
        let line: AskAnswer.Line
        let day: LocalDay
        let place: String?
    }

    /// The latest first.
    private func finished(_ days: ClosedRange<LocalDay>) -> [Finished] {
        var found: [(date: Date, item: Finished)] = []
        for task in allTasks.map(\.task) + archivedTasks where task.isCompleted {
            guard let date = task.completedAt else { continue }
            let day = LocalDay(containing: date, in: .current)
            guard days.contains(day) else { continue }
            let place = category(task.categoryID ?? project(task.projectID)?.categoryID)?.name
            let target: AskAnswer.Target? = taskRow(task.id) == nil ? nil : .task(task.id)
            found.append((date, Finished(
                line: .init(id: "done-\(task.id)", title: task.title, detail: length(days) == 1 ? clock(date) : day.shortText, symbol: "circle", isDone: true, target: target),
                day: day, place: place
            )))
        }
        for row in occurrenceRows where row.isCompleted {
            let day = LocalDay(containing: row.effectiveDate, in: .current)
            guard days.contains(day) else { continue }
            let owner = row.owner.kind == .task ? taskRow(row.owner.id)?.task : nil
            found.append((row.effectiveDate, Finished(
                line: .init(id: "done-\(row.id)", title: row.title, detail: length(days) == 1 ? nil : day.shortText, symbol: "repeat", isDone: true, target: .day(day)),
                day: day, place: category(owner?.categoryID ?? project(owner?.projectID)?.categoryID)?.name
            )))
        }
        return found.sorted { $0.date > $1.date }.map(\.item)
    }

    /// "Work 4, Personal 2".
    private func places(_ items: [Finished]) -> String? {
        let counts = Dictionary(grouping: items.compactMap(\.place)) { $0 }.map { ($0.key, $0.value.count) }
            .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0 < $1.0 }
        return counts.count < 2 ? nil : counts.prefix(3).map { "\($0.0) \($0.1)" }.joined(separator: ", ")
    }

    private func finishedText(_ items: [Finished], _ days: ClosedRange<LocalDay>, _ place: String) -> String {
        guard !items.isEmpty else { return "You finished nothing \(place)." }
        var text = "You finished \(items.count == 1 ? "one thing" : "\(items.count) things") \(place)"
        if let places = places(items) { text += " (\(places))" }
        text += "."
        // A whole week that is over can be compared with the one before it.
        if length(days) == 7, days.upperBound < todayDay {
            let before = finished(days.lowerBound.adding(days: -7)...days.lowerBound.adding(days: -1)).count
            if before != items.count { text += " That is \(abs(items.count - before)) \(items.count > before ? "more" : "fewer") than the week before." }
        }
        return text
    }

    private func done(_ days: ClosedRange<LocalDay>) -> AskAnswer {
        let items = finished(days)
        return AskAnswer(
            text: finishedText(items, days, span(days, isPast: true)),
            sections: [section("done", nil, items.map(\.line), 20)].compactMap { $0 }
        )
    }

    private func summary(_ days: ClosedRange<LocalDay>) -> AskAnswer {
        var paragraphs: [String] = [], sections: [AskAnswer.Section?] = []
        let isOneDay = length(days) == 1
        if days.lowerBound <= todayDay {
            let past = days.lowerBound...min(days.upperBound, todayDay)
            let items = finished(past)
            paragraphs.append(finishedText(items, days, span(days, isPast: days.upperBound < todayDay) + (days.upperBound >= todayDay ? " so far" : "")))
            sections.append(section("done", "Done", items.map(\.line), 6))
        }
        if days.upperBound >= todayDay {
            let ahead = max(days.lowerBound, todayDay)...days.upperBound
            var open: [(day: LocalDay, item: DayItem)] = []
            for day in all(ahead) {
                for item in dayItems(on: day) where !item.isCompleted {
                    if case .occurrence(let row) = item, row.isPaused { continue }
                    open.append((day, item))
                }
            }
            let place = isOneDay ? "" : days.lowerBound > todayDay ? " \(span(days))" : " until \(name(days.upperBound, inSentence: true).replacingOccurrences(of: "on ", with: ""))"
            var sentences = [open.isEmpty ? "Nothing \(isOneDay && ahead.lowerBound == todayDay ? "is left" : "is planned")\(place)."
                : "\(things(open.count)) \(open.count == 1 ? "is" : "are") still ahead\(place)."]
            let range = DateInterval(start: max(ahead.lowerBound.start(in: .current), now.date), end: ahead.upperBound.adding(days: 1).start(in: .current))
            let booked = assistantAgenda.items.compactMap { $0.interval.intersection(with: range) }.filter { $0.duration > 0 }
            let hours = merged(booked).reduce(0) { $0 + $1.duration }
            if hours >= 60 { sentences.append("\(durationText(hours)) \(hours == 3600 ? "is" : "are") booked.") }
            if !isOneDay {
                let counts = Dictionary(grouping: open) { $0.day }.mapValues(\.count)
                if let busiest = counts.max(by: { ($0.value, -$0.key.daysSinceEpoch) < ($1.value, -$1.key.daysSinceEpoch) }), busiest.value > 2 {
                    sentences.append("The busiest day is \(name(busiest.key, inSentence: true).replacingOccurrences(of: "on ", with: "")), with \(busiest.value).")
                }
            }
            let overdue = today?.overdue.count ?? 0
            if overdue > 0, days.contains(todayDay) { sentences.append("\(tasks(overdue)) overdue.") }
            paragraphs.append(sentences.joined(separator: " "))

            let overlaps = conflictLines(ahead)
            sections.append(section("conflicts", "At the same time", overlaps, 4))
            let next = AssistantNext.order(openTasks, at: now).filter { row, reason in
                switch reason {
                case .open: false
                case .due(let day): days.contains(day)
                case .important: true
                default: days.contains(todayDay)
                }
            }
            sections.append(section("important", "Most important", next.map { taskLine($0.row, reason($0.reason, $0.row.task, isShort: true)) }, 3))
            let coming = open.map { day, item in
                var line = line(item, on: day)
                if !isOneDay { line.detail = [day.shortText, line.detail].compactMap { $0 }.joined(separator: ", ") }
                // The same thing can be on several days.
                return AskAnswer.Line(id: "\(day.daysSinceEpoch)-\(line.id)", title: line.title, detail: line.detail, symbol: line.symbol, target: line.target ?? .day(day))
            }
            sections.append(section("coming", "Coming up", coming, isOneDay ? 10 : 8))
        }
        return AskAnswer(text: paragraphs.joined(separator: "\n\n"), sections: sections.compactMap { $0 })
    }

    /// Time that is booked twice counts once.
    private func merged(_ intervals: [DateInterval]) -> [DateInterval] {
        var result: [DateInterval] = []
        for interval in intervals.sorted(by: { $0.start < $1.start }) {
            if let last = result.last, interval.start <= last.end {
                result[result.count - 1] = DateInterval(start: last.start, end: max(last.end, interval.end))
            } else {
                result.append(interval)
            }
        }
        return result
    }

    // MARK: A project or an area

    private func about(_ name: String) -> AskAnswer {
        let project = projects.first { $0.title == name }
        guard project != nil || categories.contains(where: { $0.name == name }) else {
            return AskAnswer(text: "There is no project or area called “\(name)”.")
        }
        let rows = allTasks.filter { row in project.map { row.task.projectID == $0.id } ?? place(of: row.task, is: name) }
        let open = openTasks.filter { row in rows.contains { $0.id == row.id } }
        let isFinished = rows.count - open.count
        var sentences: [String] = []
        if let project {
            sentences.append("“\(name)” is \(percent(progress(of: project))) done.")
        }
        sentences.append(rows.isEmpty ? "There are no tasks in \(project == nil ? "“\(name)”" : "it") yet."
            : "\(isFinished) of \(rows.count) \(rows.count == 1 ? "task" : "tasks")\(project == nil ? " in “\(name)”" : "") \(isFinished == 1 || rows.count == 1 ? "is" : "are") finished.")
        let late = open.filter { ($0.task.deadline.map { $0.day < todayDay } ?? false) }.count
        if late > 0 { sentences.append("\(tasks(late)) past the deadline.") }
        let waiting = open.count { !$0.waitingFor.isEmpty }
        if waiting > 0 { sentences.append("\(waiting) \(waiting == 1 ? "waits" : "wait") for another task.") }
        if let next = open.compactMap({ row in row.task.deadline.map { (row.task.title, $0.day) } }).filter({ $0.1 >= todayDay }).min(by: { $0.1 < $1.1 }) {
            sentences.append("The next deadline is “\(next.0)”, \(self.name(next.1, inSentence: true)).")
        }
        let week = todayDay.adding(days: -6)...todayDay
        let recent = rows.filter { row in row.task.completedAt.map { week.contains(LocalDay(containing: $0, in: .current)) } ?? false }.count
        if recent > 0 { sentences.append("You finished \(recent) in the last 7 days.") }
        let order = AssistantNext.order(open, at: now).map(\.row)
        let rest = open.filter { row in !order.contains { $0.id == row.id } }
        return AskAnswer(text: sentences.joined(separator: " "), sections: [
            section("open", "Open", (order + rest).map { taskLine($0) }, 10)
        ].compactMap { $0 })
    }

    // MARK: Parts of an answer

    private func section(_ id: String, _ title: String?, _ lines: [AskAnswer.Line], _ limit: Int) -> AskAnswer.Section? {
        lines.isEmpty ? nil : .init(id: id, title: title, lines: Array(lines.prefix(limit)), more: max(0, lines.count - limit))
    }

    private func taskLine(_ row: TaskRow, _ detail: String? = nil) -> AskAnswer.Line {
        let time = row.nextBlock.map { $0.startDate.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute()) }
        return .init(
            id: "task-\(row.id)", title: row.task.title, detail: detail ?? time ?? when(row.task),
            symbol: row.task.schedule == nil ? "circle" : "repeat", target: .task(row.id)
        )
    }

    private func when(_ task: TaskItem) -> String {
        if let deadline = task.deadline { return "Due \(deadline.day.shortText)" }
        if task.schedule != nil { return "Repeats" }
        return task.plannedDay?.shortText ?? "No day"
    }

    private func percent(_ value: Double) -> String { "\(Int((value * 100).rounded()))%" }
    private func clock(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }

    // MARK: Free time

    private func free(_ days: ClosedRange<LocalDay>, _ minutes: Int, _ part: AssistantRequest.Part?) -> AskAnswer {
        guard part != nil || workingHours.contains(where: \.isWorkingDay) else { return withoutWorkingHours }
        let schedule = schedule(around: days, duration: TimeInterval(minutes * 60), part)
        var sections: [AskAnswer.Section] = []
        for day in all(days) {
            guard let slots = try? schedule.free(on: day, at: now), !slots.isEmpty else { continue }
            sections.append(.init(id: "\(day.daysSinceEpoch)", title: name(day), lines: slots.prefix(6).enumerated().map { index, slot in
                .init(id: "\(day.daysSinceEpoch)-\(index)", title: slot.start.rangeText(to: slot.end), detail: durationText(slot.duration), symbol: "clock")
            }))
        }
        let place = days.lowerBound == days.upperBound ? name(days.lowerBound, inSentence: true) : period(days)
        return AskAnswer(
            text: sections.isEmpty ? "You have no free time of \(durationText(TimeInterval(minutes * 60)))\(part.map { " in the \($0.rawValue)" } ?? " in your working hours") \(place)."
                : part == nil ? "In your working hours you are free:" : "You are free:",
            sections: sections
        )
    }

    private func isFree(_ interval: DateInterval) -> AskAnswer {
        let day = LocalDay(containing: interval.start, in: .current)
        let time = "\(name(day, inSentence: true)) from \(interval.start.rangeText(to: interval.end))"
        let agenda = assistantAgenda, found = agenda.overlaps(interval)
        guard !found.isEmpty else { return AskAnswer(text: "Yes, nothing is planned \(time).") }
        let times = agenda.freeStarts(near: interval, at: now).map(clock)
        let lines = found.map { AskAnswer.Line(
            id: "busy-\($0.id)", title: $0.title, detail: $0.interval.start.rangeText(to: $0.interval.end), symbol: "calendar", target: .day(day)
        ) }
        return AskAnswer(
            text: "No, you are busy \(time)." + (times.isEmpty ? "" : " The nearest free time is at \(times.joined(separator: " or "))."),
            sections: [section("busy", nil, lines, 5)].compactMap { $0 }
        )
    }

    /// The first free time that is long enough, as a change to approve.
    private func slot(_ title: String, _ days: ClosedRange<LocalDay>, _ minutes: Int?, _ part: AssistantRequest.Part?) -> AskAnswer {
        guard part != nil || workingHours.contains(where: \.isWorkingDay) else { return withoutWorkingHours }
        let task = openTasks.first { $0.nextBlock == nil && $0.task.schedule == nil && $0.task.title.compare(title, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }?.task
        let length = minutes.map { TimeInterval($0 * 60) } ?? task?.estimatedDuration ?? assistantDuration
        let schedule = schedule(around: days, duration: length, part)
        let slots = all(days).flatMap { day in ((try? schedule.free(on: day, at: now)) ?? []).map { (day: day, interval: $0) } }
        let place = days.lowerBound == days.upperBound ? name(days.lowerBound, inSentence: true) : period(days)
        guard let first = slots.first else {
            return AskAnswer(text: "I found no free time of \(durationText(length))\(part.map { " in the \($0.rawValue)" } ?? " in your working hours") \(place).")
        }
        let proposal = task.flatMap { AssistantProposal.time(for: $0, at: first.interval.start, in: .current) }
            ?? AssistantProposal.task(title, at: first.interval.start, minutes: Int(length / 60), in: .current)
        let others = slots.dropFirst().map { slot in
            AskAnswer.Line(
                id: "slot-\(slot.interval.start.timeIntervalSince1970)", title: name(slot.day), detail: slot.interval.start.rangeText(to: slot.interval.end),
                symbol: "clock", target: .day(slot.day)
            )
        }
        return AskAnswer(
            text: "The first free time for \(durationText(length)) is \(name(first.day, inSentence: true)) at \(clock(first.interval.start)).",
            sections: [section("slots", "Also free", others, 4)].compactMap { $0 }, proposals: proposal.map { [$0] } ?? []
        )
    }

    private func upcoming() -> AskAnswer {
        var events = workBlocks.filter { $0.taskID == nil && $0.startDate > now.date }.map { block in
            (start: block.startDate, title: block.title, isAllDay: block.isAllDaySpan, id: "block-\(block.id)")
        }
        events += appleEvents.filter { $0.start > now.date }.map { ($0.start, $0.title, $0.isAllDay, "apple-\($0.id)") }
        events.sort { $0.start < $1.start }
        guard let first = events.first else { return AskAnswer(text: "No events are coming up.") }
        let day = LocalDay(containing: first.start, in: .current)
        let left = first.start.timeIntervalSince(now.date)
        let time = first.isAllDay ? name(day, inSentence: true) : "\(name(day, inSentence: true)) at \(clock(first.start))"
        let lines = events.dropFirst().prefix(4).map { event in
            let day = LocalDay(containing: event.start, in: .current)
            return AskAnswer.Line(
                id: event.id, title: event.title, detail: event.isAllDay ? day.shortText : "\(day.shortText), \(clock(event.start))", symbol: "calendar", target: .day(day)
            )
        }
        return AskAnswer(
            text: "“\(first.title)” is next, \(time)" + (!first.isAllDay && left >= 60 && left < 86_400 ? ", in \(durationText(left))." : "."),
            sections: [section("upcoming", "After that", lines, 4)].compactMap { $0 }
        )
    }

    private func load(_ days: ClosedRange<LocalDay>) -> AskAnswer {
        let agenda = assistantAgenda
        let loads = all(days).map { day in
            let range = DateInterval(start: day.start(in: .current), end: day.adding(days: 1).start(in: .current))
            let hours = merged(agenda.items.compactMap { $0.interval.intersection(with: range) }.filter { $0.duration > 0 }).reduce(0) { $0 + $1.duration }
            return (day: day, hours: hours, count: dayItems(on: day).count { !$0.isCompleted })
        }
        let total = loads.reduce(0) { $0 + $1.hours }
        var text = total < 60 ? "Nothing has a time \(span(days))." : "\(durationText(total)) \(total == 3600 ? "is" : "are") booked \(span(days))."
        let sorted = loads.sorted { ($0.hours, Double($0.count)) != ($1.hours, Double($1.count)) ? ($0.hours, Double($0.count)) > ($1.hours, Double($1.count)) : $0.day < $1.day }
        if sorted.count > 1, let most = sorted.first, let least = sorted.last, most.count > 0 {
            func plain(_ day: LocalDay) -> String { name(day, inSentence: true).replacingOccurrences(of: "on ", with: "") }
            text += " The busiest day is \(plain(most.day)), the quietest \(plain(least.day))."
        }
        return AskAnswer(text: text, sections: [section("load", nil, loads.map { load in
            .init(
                id: "load-\(load.day.daysSinceEpoch)", title: name(load.day),
                detail: load.count == 0 && load.hours == 0 ? "Free" : [load.hours >= 60 ? durationText(load.hours) : nil, load.count == 1 ? "1 thing" : "\(load.count) things"].compactMap { $0 }.joined(separator: ", "),
                symbol: "calendar", target: .day(load.day)
            )
        }, 31)].compactMap { $0 })
    }

    private var withoutWorkingHours: AskAnswer {
        AskAnswer(
            text: "I need your working hours to find free time. You can change them in Settings, under Working Hours.",
            needsWorkingHours: workingHours.isEmpty
        )
    }

    // MARK: A day or a week

    /// The hour that something is at. Nil if it is for the whole day.
    private func hour(_ item: DayItem) -> Int? {
        let date: Date? = switch item {
        case .task: nil
        case .timedTask(_, let block): block.isAllDaySpan ? nil : block.startDate
        case .block(let block): block.isAllDaySpan ? nil : block.startDate
        case .event(let event): if case .timed(let start, _) = event.timing { start } else { nil }
        case .occurrence(let row): row.effectiveDate
        case .appleEvent(let event): event.isAllDay ? nil : event.start
        }
        return date.map { LocalDateTime($0, in: .current).hour }
    }

    private func show(_ days: ClosedRange<LocalDay>, _ part: AssistantRequest.Part?) -> AskAnswer {
        let isOneDay = days.lowerBound == days.upperBound
        var sections: [AskAnswer.Section] = []
        var total = 0, done = 0
        for day in all(days) {
            let items = dayItems(on: day).filter { item in
                if case .occurrence(let occurrence) = item, occurrence.isPaused { return false }
                return part.map { part in hour(item).map(part.hours.contains) ?? false } ?? true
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
        var place = isOneDay || days.upperBound < todayDay ? span(days) : days.lowerBound == todayDay ? period(days) : span(days)
        if let part { place += " in the \(part.rawValue)" }
        var sentences = [total == 0 ? "There is nothing \(place)." : "\(things(total)) \(place)" + (done > 0 ? ", \(done) done." : ".")]
        if part == nil, days.contains(todayDay), let today {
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
            return .init(id: item.id, title: row.task.title, detail: detail, symbol: "circle", isDone: item.isCompleted, target: .task(row.id))
        case .timedTask(let row, let block):
            return .init(
                id: item.id, title: row.task.title, detail: block.isAllDaySpan ? "All day" : time(block.startDate),
                symbol: "circle", isDone: item.isCompleted, target: .task(row.id)
            )
        case .block(let block):
            return .init(id: item.id, title: block.title, detail: block.isAllDaySpan ? "All day" : time(block.startDate), symbol: "calendar", target: .day(day))
        case .event(let event):
            var detail = "All day"
            if case .timed(let start, _) = event.timing { detail = time(start) }
            return .init(id: item.id, title: event.title, detail: detail, symbol: "calendar", target: .day(day))
        case .occurrence(let occurrence):
            return .init(
                id: item.id, title: occurrence.title, detail: time(occurrence.effectiveDate), symbol: "repeat", isDone: item.isCompleted, target: .day(day)
            )
        case .appleEvent(let event):
            return .init(id: item.id, title: event.title, detail: event.isAllDay ? "All day" : time(event.start), symbol: "calendar", target: .day(day))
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
                    detail: row.task.deadline.map { "Due \($0.day.shortText)" } ?? row.task.plannedDay?.shortText, symbol: "circle", target: .task(row.id)
                )
            case .occurrence(let row):
                AskAnswer.Line(
                    id: "\(row.owner.id)-\(row.occurrence.id.originalDay)", title: row.title,
                    detail: LocalDay(containing: row.occurrence.effectiveDate, in: .current).shortText, symbol: "repeat"
                )
            }
        }
        return AskAnswer(
            text: "\(tasks(overdue.count)) overdue. Say “Plan my week” and I will look for a time, or “Move all overdue tasks to tomorrow”.",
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

    /// Nothing of the usual length fits any more. Today is left out, because it is always filling up.
    func isWorkingDayFull(_ day: LocalDay) -> Bool {
        guard day > todayDay, workingHours.contains(where: { $0.weekday == day.weekday && $0.isWorkingDay }) else { return false }
        return (try? schedule(around: day...day, duration: assistantDuration).free(on: day, at: now).isEmpty) ?? false
    }

    private func schedule(around days: ClosedRange<LocalDay>, duration: TimeInterval, _ part: AssistantRequest.Part? = nil) -> AssistantSchedule {
        let around = all(days.lowerBound.adding(days: -1)...days.upperBound.adding(days: 1))
        var busy: [DateInterval] = []
        for day in around {
            busy += occurrences(on: day).filter { !$0.isCompleted && !$0.isPaused }.map {
                DateInterval(start: $0.effectiveDate, duration: max(0, $0.estimatedDuration ?? assistantDuration))
            }
            busy += appleEvents(on: day).filter { !$0.isAllDay && $0.end >= $0.start }.map { DateInterval(start: $0.start, end: $0.end) }
        }
        return AssistantSchedule(
            workingHours: part.map(hours) ?? workingHours, events: events, workBlocks: workBlocks, busy: busy,
            buffer: TimeInterval(AppSettings.bufferMinutes * 60), duration: duration
        )
    }

    /// A part of the day has its own hours, also outside the working hours.
    private func hours(_ part: AssistantRequest.Part) -> [WorkingHoursRule] {
        let (start, end) = switch part {
        case .morning: (8, 12)
        case .afternoon: (12, 18)
        case .evening: (17, 22)
        }
        return Weekday.allCases.compactMap { try? WorkingHoursRule(weekday: $0, isWorkingDay: true, startMinutes: start * 60, endMinutes: end * 60) }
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

    private func length(_ days: ClosedRange<LocalDay>) -> Int {
        days.upperBound.daysSinceEpoch - days.lowerBound.daysSinceEpoch + 1
    }

    /// "today", "this week", "in June", as the user would say it.
    private func span(_ days: ClosedRange<LocalDay>, isPast: Bool = false) -> String {
        if length(days) == 1 {
            return days.lowerBound == todayDay.adding(days: -1) ? "yesterday" : name(days.lowerBound, inSentence: true)
        }
        if length(days) > 7 { return "in " + days.lowerBound.start(in: .current).formatted(.dateTime.month(.wide)) }
        if days.contains(todayDay) { return "this week" }
        return days.upperBound < todayDay ? "last week" : "next week"
    }

    private func things(_ count: Int) -> String { count == 1 ? "One thing" : "\(count) things" }
    private func tasks(_ count: Int) -> String { count == 1 ? "One task is" : "\(count) tasks are" }
}
