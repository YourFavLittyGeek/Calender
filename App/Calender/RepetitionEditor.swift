import SwiftUI
import Domain
import Application

// MARK: - Repetition draft

/// One repetition rule being edited, in the editor's own terms.
/// Converts to and from the core's `RecurrenceRule` — the only rule
/// type there is. Combinations the core refuses (chosen weekdays on
/// a daily rule, a monthly position on a weekly rule, the reserved
/// `custom` frequency) cannot be built here, and the ones that can
/// still be wrong (no weekdays chosen, an end before the start, a
/// changed occurrence count without a new series) are refused
/// inline by `problems(...)`, before anything is saved.
struct RepetitionDraft: Equatable {
    var frequency: RecurrenceFrequency = .daily
    var interval: Int = 1
    var weekdays: Set<Weekday> = []
    var monthlyMode: MonthlyMode = .sameDay
    var ordinal: WeekdayOrdinal = .first
    var monthlyWeekday: Weekday = .monday
    /// First occurrence of the (new) schedule, local wall-clock.
    var start: Date = Date()
    var endMode: EndMode = .never
    var endDate: Date = Date()
    var count: Int = 10
    /// Editing an existing series: counting toward the occurrence
    /// limit starts again. The only way to change the count — the
    /// core keeps the limit with the series otherwise.
    var startsNewSeries: Bool = false
    /// The day of the month an existing rule repeats on, used while
    /// the start stays on `anchoredStart`: a rule for the 31st whose
    /// next date is 28 February is still a rule for the 31st.
    private var anchorDay: Int?
    private var anchoredStart: LocalDay?

    enum MonthlyMode: String, CaseIterable, Identifiable {
        case sameDay, position, lastDay, lastBusinessDay
        var id: Self { self }
        var title: String {
            switch self {
            case .sameDay: "Same day of the month"
            case .position: "A weekday of the month"
            case .lastDay: "Last day of the month"
            case .lastBusinessDay: "Last weekday (Mon–Fri)"
            }
        }
    }

    enum EndMode: String, CaseIterable, Identifiable {
        case never, onDate, afterCount
        var id: Self { self }
        var title: String {
            switch self {
            case .never: "Never"
            case .onDate: "On a date"
            case .afterCount: "After a number of times"
            }
        }
    }

    init() {}

    /// From an existing rule. A `custom` rule (stored safely, not
    /// expandable by this version) starts as daily: saving replaces
    /// it with a rule this version can show, which the editor says.
    init(rule: RecurrenceRule, start: LocalDateTime) {
        frequency = rule.frequency == .custom ? .daily : rule.frequency
        interval = max(1, rule.interval)
        weekdays = rule.weekdays ?? []
        self.start = start.date(in: .current)
        switch rule.end {
        case .onDay(let day):
            endMode = .onDate
            endDate = day.start(in: .current)
        case .legacyInstant(let date):
            endMode = .onDate
            endDate = date
        case nil:
            endMode = rule.occurrenceLimit == nil ? .never : .afterCount
        }
        if let limit = rule.occurrenceLimit {
            count = limit
            if endMode == .never { endMode = .afterCount }
        }
        if let position = rule.monthlyPosition {
            switch position {
            case .weekday(let ordinal, let weekday):
                monthlyMode = .position
                self.ordinal = ordinal
                monthlyWeekday = weekday
            case .lastDay:
                monthlyMode = .lastDay
            case .lastBusinessDay:
                monthlyMode = .lastBusinessDay
            }
        }
    }

    /// An existing schedule as it is, beginning on its next date (or
    /// today, if it has none left), so that changing one thing about
    /// it does not move the days it repeats on.
    static func continuing(
        _ rule: RecurrenceRule, from start: LocalDateTime,
        today: LocalDay, firstWeekday: Weekday
    ) -> RepetitionDraft {
        var draft = RepetitionDraft(rule: rule, start: start)
        let anchor = rule.anchorDayOfMonth ?? start.day.day
        draft.anchorDay = anchor
        draft.anchoredStart = start.day
        let next = draft.nextDay(onOrAfter: today, firstWeekday: firstWeekday) ?? today
        draft.start = start.on(next).date(in: .current)
        draft.anchoredStart = next
        return draft
    }

    private var monthDay: Int {
        if let anchorDay, anchoredStart == startDay { return anchorDay }
        return startDay.day
    }

    private func nextDay(onOrAfter first: LocalDay, firstWeekday: Weekday) -> LocalDay? {
        if frequency == .selectedWeekdays, weekdays.isEmpty { return nil }
        let endDay = endMode == .onDate
            ? LocalDay(containing: endDate, in: .current) : nil
        var day = max(first, startDay)
        // Bounded: the longest interval is 99 years.
        for _ in 0..<(366 * 100) {
            if let endDay, day > endDay { return nil }
            if matches(day, firstWeekday: firstWeekday) { return day }
            day = day.adding(days: 1)
        }
        return nil
    }

    var startDay: LocalDay { LocalDay(containing: start, in: .current) }
    var startDateTime: LocalDateTime { LocalDateTime(start, in: .current) }

    /// The core rule. `occurrenceLimit` is set only when a count was
    /// chosen; nil on an existing series keeps the series' limit,
    /// which is the core's own rule for a schedule change.
    var rule: RecurrenceRule {
        let isMonthly = [.monthly, .quarterly, .yearly].contains(frequency)
        let position: MonthlyPosition? = switch monthlyMode {
        case _ where !isMonthly: nil
        case .sameDay: nil
        case .position: .weekday(ordinal, monthlyWeekday)
        case .lastDay: .lastDay
        case .lastBusinessDay: .lastBusinessDay
        }
        return RecurrenceRule(
            frequency: frequency,
            interval: max(1, interval),
            weekdays: frequency == .selectedWeekdays ? weekdays : nil,
            end: endMode == .onDate
                ? .onDay(LocalDay(containing: endDate, in: .current)) : nil,
            occurrenceLimit: endMode == .afterCount ? max(1, count) : nil,
            anchorDayOfMonth: isMonthly && monthlyMode == .sameDay ? monthDay : nil,
            monthlyPosition: position
        )
    }

    /// Why this draft cannot be saved yet, in plain words. Empty
    /// means the core will accept the rule's shape; the core still
    /// has the last word (a completion today, a planned change).
    func problems(
        today: LocalDay, isExisting: Bool, existingLimit: Int?
    ) -> [String] {
        var problems: [String] = []
        if frequency == .custom {
            problems.append(
                "Custom repetition cannot be shown by this version. "
                    + "Choose one of the frequencies above instead."
            )
        }
        if frequency == .selectedWeekdays, weekdays.isEmpty {
            problems.append("Choose at least one weekday.")
        }
        if startDay < today {
            problems.append(
                isExisting
                    ? "A new schedule cannot begin before today; earlier days keep the schedule they had."
                    : "The first occurrence cannot be before today."
            )
        }
        if endMode == .onDate,
           LocalDay(containing: endDate, in: .current) < startDay {
            problems.append("The end date is before the first occurrence.")
        }
        if endMode == .afterCount, count < 1 {
            problems.append("It must happen at least once.")
        }
        if isExisting, !startsNewSeries, endMode == .afterCount,
           count != existingLimit {
            problems.append(
                "The number of times belongs to the whole series and "
                    + "cannot change with the schedule. Turn on "
                    + "“Start counting again” to begin a new series "
                    + "with this count, or keep "
                    + (existingLimit.map { "\($0)" } ?? "no limit") + "."
            )
        }
        return problems
    }

    /// The next occurrences this draft would produce, for the
    /// editor's preview tiles. Mirrors the core's sequence rules
    /// (clamped monthly anchor, monthly position, week interval
    /// from the configured first weekday); the core still decides
    /// on save. Empty when the draft cannot produce days yet.
    func previewDays(firstWeekday: Weekday, limit: Int = 5) -> [LocalDay] {
        guard frequency != .custom else { return [] }
        if frequency == .selectedWeekdays, weekdays.isEmpty { return [] }
        let endDay = endMode == .onDate
            ? LocalDay(containing: endDate, in: .current) : nil
        let maxCount = endMode == .afterCount ? max(1, count) : Int.max
        var days: [LocalDay] = []
        var day = startDay
        // Bounded scan: five yearly occurrences fit well inside.
        for _ in 0..<(366 * 8) {
            if let endDay, day > endDay { break }
            if days.count >= min(limit, maxCount) { break }
            if matches(day, firstWeekday: firstWeekday) { days.append(day) }
            day = day.adding(days: 1)
        }
        return days
    }

    private func matches(_ day: LocalDay, firstWeekday: Weekday) -> Bool {
        let offset = day.daysSinceEpoch - startDay.daysSinceEpoch
        guard offset >= 0 else { return false }
        switch frequency {
        case .daily, .everyXDays:
            return offset % max(1, interval) == 0
        case .weekly:
            return offset % (7 * max(1, interval)) == 0
        case .selectedWeekdays:
            guard weekdays.contains(day.weekday) else { return false }
            func weekStart(_ d: LocalDay) -> Int {
                d.daysSinceEpoch - (d.weekday.rawValue - firstWeekday.rawValue + 7) % 7
            }
            let weeks = (weekStart(day) - weekStart(startDay)) / 7
            return weeks % max(1, interval) == 0
        case .monthly, .quarterly, .yearly:
            let step = max(1, interval)
                * (frequency == .monthly ? 1 : frequency == .quarterly ? 3 : 12)
            let months = (day.year - startDay.year) * 12 + day.month - startDay.month
            guard months >= 0, months % step == 0 else { return false }
            let daysInMonth = LocalDay.daysInMonth(day.month, year: day.year)
            switch monthlyMode {
            case .sameDay:
                return day.day == min(monthDay, daysInMonth)
                    && day >= startDay
            case .lastDay:
                return day.day == daysInMonth
            case .lastBusinessDay:
                var candidate = daysInMonth
                while candidate > 1 {
                    let weekday = LocalDay(
                        daysSinceEpoch: day.daysSinceEpoch - (day.day - candidate)
                    )?.weekday
                    if weekday != .saturday, weekday != .sunday { break }
                    candidate -= 1
                }
                return day.day == candidate
            case .position:
                guard day.weekday == monthlyWeekday else { return false }
                switch ordinal {
                case .first: return day.day <= 7
                case .second: return (8...14).contains(day.day)
                case .third: return (15...21).contains(day.day)
                case .fourth: return (22...28).contains(day.day)
                case .last: return day.day + 7 > daysInMonth
                }
            }
        case .custom:
            return false
        }
    }

    /// "Every 2 weeks on Mon, Wed · 10 times", for receipts and rows.
    var summary: String {
        var text = Self.frequencySummary(
            frequency: frequency, interval: interval, weekdays: weekdays,
            monthlyMode: monthlyMode, ordinal: ordinal,
            monthlyWeekday: monthlyWeekday, startDay: startDay
        )
        switch endMode {
        case .never:
            break
        case .onDate:
            text += " · until \(LocalDay(containing: endDate, in: .current).text)"
        case .afterCount:
            text += " · \(count) \(count == 1 ? "time" : "times")"
        }
        return text
    }

    static func summary(of rule: RecurrenceRule, start: LocalDateTime) -> String {
        RepetitionDraft(rule: rule, start: start).summary
    }

    private static func frequencySummary(
        frequency: RecurrenceFrequency, interval: Int,
        weekdays: Set<Weekday>, monthlyMode: MonthlyMode,
        ordinal: WeekdayOrdinal, monthlyWeekday: Weekday,
        startDay: LocalDay
    ) -> String {
        let every = interval > 1 ? "Every \(interval) " : ""
        switch frequency {
        case .daily:
            return interval > 1 ? "Every \(interval) days" : "Daily"
        case .everyXDays:
            return "Every \(interval) \(interval == 1 ? "day" : "days")"
        case .weekly:
            return interval > 1
                ? "Every \(interval) weeks on \(weekdayName(startDay.weekday))"
                : "Weekly on \(weekdayName(startDay.weekday))"
        case .selectedWeekdays:
            let names = weekdays
                .sorted { ($0.rawValue + 5) % 7 < ($1.rawValue + 5) % 7 }
                .map { weekdayName($0) }
            let days = names.isEmpty ? "no days chosen" : names.joined(separator: ", ")
            return interval > 1
                ? "Every \(interval) weeks on \(days)" : "Weekly on \(days)"
        case .monthly, .quarterly, .yearly:
            let unit = switch frequency {
            case .monthly: interval > 1 ? "months" : "month"
            case .quarterly: interval > 1 ? "quarters" : "quarter"
            default: interval > 1 ? "years" : "year"
            }
            let when = switch monthlyMode {
            case .sameDay: "on day \(startDay.day)"
            case .position:
                "on the \(ordinalName(ordinal)) \(weekdayName(monthlyWeekday))"
            case .lastDay: "on the last day"
            case .lastBusinessDay: "on the last weekday"
            }
            return "\(every.isEmpty ? "Every " : every)\(unit) \(when)"
                .replacingOccurrences(of: "Every month", with: "Monthly")
                .replacingOccurrences(of: "Every quarter", with: "Quarterly")
                .replacingOccurrences(of: "Every year", with: "Yearly")
        case .custom:
            return "Custom repetition (cannot be shown by this version)"
        }
    }

    static func weekdayName(_ weekday: Weekday) -> String {
        switch weekday {
        case .monday: "Mon"
        case .tuesday: "Tue"
        case .wednesday: "Wed"
        case .thursday: "Thu"
        case .friday: "Fri"
        case .saturday: "Sat"
        case .sunday: "Sun"
        }
    }

    private static func ordinalName(_ ordinal: WeekdayOrdinal) -> String {
        switch ordinal {
        case .first: "first"
        case .second: "second"
        case .third: "third"
        case .fourth: "fourth"
        case .last: "last"
        }
    }
}

// MARK: - Editor

/// Create or edit a routine, make a task repeat (or change how it
/// repeats), or choose repetition during quick capture. Entry
/// points: Areas → Routines (new, and tapping a routine), a task
/// card's long-press menu, the repetition sheet, and capture's
/// Repeat button. Saving goes through the core's schedule
/// operations, so earlier days and completed/skipped/moved
/// occurrences keep exactly what they had.
struct RepetitionEditorSheet: View {
    enum Target {
        case newRoutine(categoryID: UUID?)
        case routine(Routine)
        case task(TaskItem)
        /// Quick capture: choose now, applied to the task when it is
        /// saved. Nil draft means "does not repeat".
        case capture(initial: RepetitionDraft?, onSave: (RepetitionDraft?) -> Void)
    }

    let target: Target
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var title: String
    @State private var notes: String
    @State private var categoryID: UUID?
    @State private var durationMinutes: Int
    @State private var draft: RepetitionDraft
    /// The repetition as the editor opened, to tell whether it changed.
    @State private var openedDraft: RepetitionDraft?
    @State private var doesNotRepeat: Bool
    @State private var problem: String?
    @State private var isSaving = false
    @State private var confirmsStop = false
    @State private var confirmsDelete = false
    /// Custom stamp tapped: the ribbon editor stays open even if
    /// the draft happens to match a preset again.
    @State private var forceCustom = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(target: Target) {
        self.target = target
        switch target {
        case .newRoutine(let categoryID):
            _title = State(initialValue: "")
            _notes = State(initialValue: "")
            _categoryID = State(initialValue: categoryID)
            _durationMinutes = State(initialValue: 0)
            var draft = RepetitionDraft()
            draft.start = Self.defaultStart()
            _draft = State(initialValue: draft)
            _doesNotRepeat = State(initialValue: false)
        case .routine(let routine):
            _title = State(initialValue: routine.title)
            _notes = State(initialValue: routine.notes)
            _categoryID = State(initialValue: routine.categoryID)
            _durationMinutes = State(
                initialValue: routine.estimatedDuration.map { Int($0 / 60) } ?? 0
            )
            _draft = State(initialValue: Self.editDraft(
                schedule: routine.schedule, fallbackRule: routine.recurrenceRule,
                fallbackStart: routine.start
            ))
            _doesNotRepeat = State(initialValue: false)
        case .task(let task):
            _title = State(initialValue: task.title)
            _notes = State(initialValue: task.notes)
            _categoryID = State(initialValue: task.categoryID)
            _durationMinutes = State(
                initialValue: task.estimatedDuration.map { Int($0 / 60) } ?? 0
            )
            if let rule = task.recurrenceRule, let start = task.recurrenceStart {
                _draft = State(initialValue: Self.editDraft(
                    schedule: task.schedule, fallbackRule: rule, fallbackStart: start
                ))
            } else {
                var draft = RepetitionDraft()
                draft.start = Self.defaultStart()
                _draft = State(initialValue: draft)
            }
            _doesNotRepeat = State(initialValue: false)
        case .capture(let initial, _):
            _title = State(initialValue: "")
            _notes = State(initialValue: "")
            _categoryID = State(initialValue: nil)
            _durationMinutes = State(initialValue: 0)
            var draft = initial ?? RepetitionDraft()
            if initial == nil { draft.start = Self.defaultStart() }
            _draft = State(initialValue: draft)
            _doesNotRepeat = State(initialValue: initial == nil)
        }
        _openedDraft = State(initialValue: _draft.wrappedValue)
    }

    /// Today at the next hour, so a new series starts in the future
    /// of today rather than already missed.
    private static func defaultStart() -> Date {
        let now = Date()
        let hour = Calendar.current.component(.hour, from: now)
        return Calendar.current.date(
            bySettingHour: min(hour + 1, 23), minute: 0, second: 0, of: now
        ) ?? now
    }

    /// Editing starts from the rule now in effect and its next date,
    /// so a change keeps the days it repeats on unless the user picks
    /// others. If something was already completed today, the new
    /// schedule begins tomorrow — the core decides, and the footer
    /// says so.
    private static func editDraft(
        schedule: RecurrenceSchedule?, fallbackRule: RecurrenceRule,
        fallbackStart: LocalDateTime
    ) -> RepetitionDraft {
        let today = LocalDay(containing: Date(), in: .current)
        let plan = schedule?.version(on: today)?.plan
            ?? schedule?.versions.last?.plan
        let rule = plan?.rule ?? fallbackRule
        let time = plan?.start ?? fallbackStart
        return .continuing(
            rule, from: time, today: today,
            firstWeekday: AppSettings.resolvedFirstWeekday
        )
    }

    private var isRoutine: Bool {
        switch target {
        case .newRoutine, .routine: true
        case .task, .capture: false
        }
    }

    private var isExisting: Bool {
        switch target {
        case .routine, .task: true
        case .newRoutine, .capture: false
        }
    }

    private var existingSchedule: RecurrenceSchedule? {
        switch target {
        case .routine(let routine): routine.schedule
        case .task(let task): task.schedule
        case .newRoutine, .capture: nil
        }
    }

    private var existingLimit: Int? {
        existingSchedule?.series.last?.occurrenceLimit
    }

    private var existingRuleIsCustom: Bool {
        switch target {
        case .routine(let routine):
            return routine.schedule?.versions.last?.plan?.rule.frequency == .custom
        case .task(let task):
            return task.schedule?.versions.last?.plan?.rule.frequency == .custom
        case .newRoutine, .capture:
            return false
        }
    }

    private var isStopped: Bool {
        guard let schedule = existingSchedule else { return false }
        return !schedule.repeats(onOrAfter: model.todayDay)
    }

    private var isPaused: Bool {
        existingSchedule?.isPaused(on: model.todayDay) ?? false
    }

    /// Whether saving must change the schedule. A new title or area
    /// alone must not: the days stay exactly as they were.
    private var changesSchedule: Bool {
        !isExisting || existingSchedule == nil || isStopped
            || existingRuleIsCustom || draft != openedDraft
    }

    private var problems: [String] {
        var problems: [String] = []
        if isRoutine,
           title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            problems.append("A routine needs a title.")
        }
        if !doesNotRepeat, changesSchedule {
            problems += draft.problems(
                today: model.todayDay, isExisting: isExisting && !isStopped,
                existingLimit: existingLimit
            )
        }
        return problems
    }

    var body: some View {
        NavigationStack {
            PageForm {
                if existingRuleIsCustom {
                    Section {
                        Label(
                            "This repeats in a way this version cannot "
                                + "show. Saving here replaces it with the "
                                + "rule below; what was already completed "
                                + "stays completed.",
                            systemImage: "exclamationmark.triangle.fill"
                        )
                        .font(TypeScale.subhead)
                        .foregroundStyle(Color.overdue)
                    }
                }
                if isStopped {
                    Section {
                        Label(
                            "This series has stopped. Saving starts it "
                                + "again from the day below; the past "
                                + "keeps the schedule it had.",
                            systemImage: "pause.circle"
                        )
                        .font(TypeScale.subhead)
                        .foregroundStyle(Color.secondaryText)
                    }
                }
                if isRoutine {
                    routineFields
                }
                if case .capture = target {
                    Section {
                        Toggle("Repeats", isOn: Binding(
                            get: { !doesNotRepeat },
                            set: { doesNotRepeat = !$0 }
                        ))
                    } footer: {
                        Text("Applied when the task is saved. If it cannot be applied, the task is still saved and capture says why.")
                    }
                }
                if !doesNotRepeat {
                    presetSection
                    if showsRibbon {
                        ribbonSection
                    }
                    if [.monthly, .quarterly, .yearly].contains(draft.frequency) {
                        monthlySection
                    }
                    startSection
                    previewSection
                    endSection
                    if isExisting, !isStopped {
                        seriesSection
                    }
                }
                if !problems.isEmpty {
                    Section {
                        ForEach(problems, id: \.self) { problem in
                            Label(problem, systemImage: "exclamationmark.triangle.fill")
                                .font(TypeScale.subhead)
                                .foregroundStyle(Color.overdue)
                        }
                    }
                }
                if let problem {
                    Section {
                        Label(problem, systemImage: "exclamationmark.triangle.fill")
                            .font(TypeScale.subhead)
                            .foregroundStyle(Color.overdue)
                    }
                }
                if isExisting, !isStopped {
                    existingActions
                }
            }
            .settingsPaperList()
            .navigationTitle(navigationTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(isSaving || !problems.isEmpty)
                        .accessibilityIdentifier("repetition-save")
                }
            }
            .confirmationDialog(
                "Stop repeating?", isPresented: $confirmsStop,
                titleVisibility: .visible
            ) {
                Button("Stop Repeating", role: .destructive) { stop() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("No more occurrences from today. Everything before today, and everything completed, is kept.")
            }
            .confirmationDialog(
                "Delete this routine?", isPresented: $confirmsDelete,
                titleVisibility: .visible
            ) {
                Button("Delete to Trash", role: .destructive) { deleteRoutine() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("The routine goes to Trash, with Undo offered right after.")
            }
        }
        .feedbackHost()
    }

    private var navigationTitle: String {
        switch target {
        case .newRoutine: "New Routine"
        case .routine: "Edit Routine"
        case .task: "Repetition"
        case .capture: "Repeat"
        }
    }

    private var routineFields: some View {
        Section {
            TextField("Title", text: $title)
                .accessibilityIdentifier("routine-title")
            TextField("Notes", text: $notes, axis: .vertical)
            RowPicker("Area", selection: $categoryID) {
                Text("No area").tag(UUID?.none)
                ForEach(model.categories) { category in
                    Text(category.name).tag(UUID?.some(category.id))
                }
            }
            RowPicker("Time it takes", selection: $durationMinutes) {
                Text("Not set").tag(0)
                Text("15 min").tag(15)
                Text("30 min").tag(30)
                Text("45 min").tag(45)
                Text("60 min").tag(60)
                Text("90 min").tag(90)
            }
        }
    }

    // MARK: A · Preset stamps

    private enum Preset: String, CaseIterable, Identifiable {
        case daily, weekdays, weekly, monthly, yearly, custom
        var id: Self { self }
        var title: String {
            switch self {
            case .daily: "Daily"
            case .weekdays: "Weekdays"
            case .weekly: "Weekly"
            case .monthly: "Monthly"
            case .yearly: "Yearly"
            case .custom: "Custom"
            }
        }
    }

    private var preset: Preset {
        if forceCustom { return .custom }
        switch (draft.frequency, draft.interval) {
        case (.daily, 1): return .daily
        case (.selectedWeekdays, 1)
            where draft.weekdays == [.monday, .tuesday, .wednesday, .thursday, .friday]:
            return .weekdays
        case (.weekly, 1): return .weekly
        case (.monthly, 1): return .monthly
        case (.yearly, 1): return .yearly
        default: return .custom
        }
    }

    private var showsRibbon: Bool {
        preset == .custom || preset == .weekly || preset == .weekdays
            || draft.frequency == .selectedWeekdays
    }

    private func apply(_ preset: Preset) {
        withAnimation(Motion.snappy(reduceMotion: reduceMotion)) {
            switch preset {
            case .daily:
                forceCustom = false
                draft.frequency = .daily
                draft.interval = 1
            case .weekdays:
                forceCustom = false
                draft.frequency = .selectedWeekdays
                draft.interval = 1
                draft.weekdays = [.monday, .tuesday, .wednesday, .thursday, .friday]
            case .weekly:
                forceCustom = false
                draft.frequency = .weekly
                draft.interval = 1
            case .monthly:
                forceCustom = false
                draft.frequency = .monthly
                draft.interval = 1
            case .yearly:
                forceCustom = false
                draft.frequency = .yearly
                draft.interval = 1
            case .custom:
                forceCustom = true
                if draft.frequency == .daily, draft.interval == 1 {
                    draft.frequency = .selectedWeekdays
                    if draft.weekdays.isEmpty {
                        draft.weekdays = [draft.startDay.weekday]
                    }
                }
            }
        }
    }

    private var presetSection: some View {
        Section {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 96), spacing: Spacing.s)],
                spacing: Spacing.s
            ) {
                ForEach(Preset.allCases) { preset in
                    stamp(preset)
                }
            }
            .padding(.vertical, Spacing.xs)
            .accessibilityIdentifier("repetition-frequency")
        } footer: {
            Text(draft.summary)
        }
    }

    /// A paper-slip stamp: mono caps, double red border and a
    /// slight rotation when it is the chosen preset.
    private func stamp(_ preset: Preset) -> some View {
        let chosen = self.preset == preset
        return Button {
            apply(preset)
        } label: {
            if Look.isGlow { glowPreset(preset, isChosen: chosen) } else {
            Text(preset.title.uppercased())
                .font(TypeScale.mono(12, weight: .semibold))
                .tracking(1.2)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(chosen ? Color.overdue : Color.secondaryText)
                .background(Color.pill.opacity(chosen ? 0 : 1),
                            in: RoundedRectangle(cornerRadius: Radius.tile,
                                                 style: .continuous))
                .overlay {
                    if chosen {
                        RoundedRectangle(cornerRadius: Radius.tile, style: .continuous)
                            .stroke(Color.overdue, lineWidth: 1.6)
                        RoundedRectangle(cornerRadius: Radius.tile - 3, style: .continuous)
                            .stroke(Color.overdue.opacity(0.75), lineWidth: 1)
                            .padding(3)
                    }
                }
                .rotationEffect(.degrees(chosen && !reduceMotion ? -2 : 0))
                .contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(preset.title)
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .accessibilityIdentifier("repetition-preset-\(preset.rawValue)")
    }

    private func glowPreset(_ preset: Preset, isChosen: Bool) -> some View {
        Text(preset.title)
            .font(isChosen ? TypeScale.calloutSemibold : TypeScale.callout)
            .foregroundStyle(isChosen ? Color.ink : Color.secondaryText)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background { GlowBuried(radius: 16).opacity(isChosen ? 1 : 0) }
            .contentShape(Rectangle())
    }

    // MARK: B · Week ribbon

    private var areaColor: Color {
        model.category(categoryID).map { Color.fill(hex: $0.colorHex) }
            ?? Color(red: 0.18, green: 0.70, blue: 0.47)
    }

    private var ribbonSection: some View {
        Section {
            ZStack(alignment: .topLeading) {
                if !Look.isGlow {
                    BookmarkRibbon()
                        .fill(areaColor)
                        .frame(width: 22, height: 52)
                        .shadow(color: areaColor.opacity(0.35), radius: 4, y: 3)
                        .offset(x: 6, y: -16)
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: Spacing.l) {
                    dayCircles
                    everyStepper
                }
                .padding(.top, Spacing.s)
            }
            .padding(.vertical, Spacing.xs)
        }
    }

    private var dayCircles: some View {
        HStack(spacing: 6) {
            ForEach(
                [Weekday.monday, .tuesday, .wednesday, .thursday,
                 .friday, .saturday, .sunday],
                id: \.self
            ) { weekday in
                let chosen = chosenWeekdays.contains(weekday)
                Button {
                    toggle(weekday)
                } label: {
                    if Look.isGlow { glowDay(weekday, isChosen: chosen) } else {
                    Text(String(RepetitionDraft.weekdayName(weekday).prefix(1)))
                        .font(TypeScale.subheadSemibold)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(
                            chosen ? areaColor : Color.pill, in: Circle()
                        )
                        .foregroundStyle(chosen ? Color.white : Color.ink)
                        .shadow(
                            color: chosen ? areaColor.opacity(0.45) : .clear,
                            radius: 6, y: 4
                        )
                        .offset(y: chosen && !reduceMotion ? -3 : 0)
                        .contentShape(Circle())
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(RepetitionDraft.weekdayName(weekday))
                .accessibilityAddTraits(chosen ? .isSelected : [])
            }
        }
        .animation(Motion.snappy(reduceMotion: reduceMotion), value: draft.weekdays)
    }

    private func glowDay(_ weekday: Weekday, isChosen: Bool) -> some View {
        Text(String(RepetitionDraft.weekdayName(weekday).prefix(1)))
            .font(TypeScale.subheadSemibold)
            .foregroundStyle(isChosen ? GlowColor.link : Color.secondaryText)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background { GlowBuried(radius: 15).opacity(isChosen ? 1 : 0) }
            .contentShape(Rectangle())
    }

    /// Days shown lit: the chosen set, or the start day for a
    /// plain weekly rule (tapping another day makes it a
    /// selected-weekdays rule).
    private var chosenWeekdays: Set<Weekday> {
        draft.frequency == .selectedWeekdays
            ? draft.weekdays : [draft.startDay.weekday]
    }

    private func toggle(_ weekday: Weekday) {
        withAnimation(Motion.snappy(reduceMotion: reduceMotion)) {
            if draft.frequency != .selectedWeekdays {
                draft.frequency = .selectedWeekdays
                draft.weekdays = [draft.startDay.weekday]
            }
            if draft.weekdays.contains(weekday) {
                draft.weekdays.remove(weekday)
            } else {
                draft.weekdays.insert(weekday)
            }
            if preset != .weekdays { forceCustom = true }
        }
    }

    private var everyStepper: some View {
        HStack(spacing: Spacing.m) {
            Text("Every")
                .font(TypeScale.body)
                .foregroundStyle(Color.ink)
            stepButton("minus", label: "Less often") {
                draft.interval = max(1, draft.interval - 1)
            }
            Text("\(draft.interval)")
                .font(TypeScale.headline)
                .monospacedDigit()
                .frame(minWidth: 28)
            stepButton("plus", label: "More often") {
                draft.interval = min(99, draft.interval + 1)
            }
            Text(intervalUnit)
                .font(TypeScale.body)
                .foregroundStyle(Color.secondaryText)
            Spacer()
            if draft.frequency == .quarterly || draft.frequency == .everyXDays {
                Text(draft.frequency == .quarterly ? "Quarterly" : "Custom interval")
                    .font(TypeScale.caption)
                    .foregroundStyle(Color.secondaryText)
            }
        }
        .accessibilityIdentifier("repetition-interval")
    }

    private func stepButton(
        _ symbol: String, label: String, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(TypeScale.icon(16))
                .frame(width: 44, height: 44)
                .background(Look.isGlow ? Color.clear : Color.pill, in: Circle())
                .foregroundStyle(Color.ink)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    // MARK: Next-five preview

    private var previewSection: some View {
        Section {
            let days = draft.previewDays(
                firstWeekday: AppSettings.resolvedFirstWeekday
            )
            if days.isEmpty {
                Text("No upcoming days with this rule yet.")
                    .font(TypeScale.subhead)
                    .foregroundStyle(Color.secondaryText)
            } else {
                HStack(spacing: Spacing.s) {
                    ForEach(days, id: \.self) { day in
                        VStack(spacing: 1) {
                            Text(Look.isGlow ? RepetitionDraft.weekdayName(day.weekday) : RepetitionDraft.weekdayName(day.weekday).uppercased())
                                .font(TypeScale.micro)
                                .tracking(Look.isGlow ? 0 : 1.4)
                                .foregroundStyle(Look.isGlow ? Color.secondaryText : Color.overdue)
                            Text("\(day.day)")
                                // At the 28pt Didot floor (was 24,
                                // below it); tiles have the room.
                                .font(Look.isGlow ? TypeScale.display(28) : TypeScale.displayBold(28))
                                .monospacedDigit()
                                .foregroundStyle(Color.ink)
                            Text(Self.monthAbbreviation(day.month))
                                .font(TypeScale.mono(10, weight: .semibold))
                                .tracking(2)
                                .foregroundStyle(Color.secondaryText)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, Spacing.s)
                        .background {
                            if Look.isGlow {
                                GlowSunken(radius: 14)
                            } else {
                                RoundedRectangle(cornerRadius: Radius.tile, style: .continuous).fill(Color.pill)
                            }
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(day.text)
                    }
                }
                .animation(Motion.snappy(reduceMotion: reduceMotion), value: days)
            }
        } header: {
            Text("Next")
        } footer: {
            Text(draft.summary)
        }
    }

    private static func monthAbbreviation(_ month: Int) -> String {
        ["JAN", "FEB", "MAR", "APR", "MAY", "JUN",
         "JUL", "AUG", "SEP", "OCT", "NOV", "DEC"][max(1, min(12, month)) - 1]
    }

    private var intervalUnit: String {
        switch draft.frequency {
        case .daily, .everyXDays:
            draft.interval == 1 ? "day" : "days"
        case .weekly, .selectedWeekdays:
            draft.interval == 1 ? "week" : "weeks"
        case .monthly:
            draft.interval == 1 ? "month" : "months"
        case .quarterly:
            draft.interval == 1 ? "quarter" : "quarters"
        case .yearly:
            draft.interval == 1 ? "year" : "years"
        case .custom:
            ""
        }
    }

    private var monthlySection: some View {
        Section("Which day") {
            RowPicker("Day", selection: $draft.monthlyMode) {
                ForEach(RepetitionDraft.MonthlyMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            if draft.monthlyMode == .position {
                RowPicker("Which", selection: $draft.ordinal) {
                    Text("First").tag(WeekdayOrdinal.first)
                    Text("Second").tag(WeekdayOrdinal.second)
                    Text("Third").tag(WeekdayOrdinal.third)
                    Text("Fourth").tag(WeekdayOrdinal.fourth)
                    Text("Last").tag(WeekdayOrdinal.last)
                }
                RowPicker("Weekday", selection: $draft.monthlyWeekday) {
                    ForEach(Weekday.allCases, id: \.self) { weekday in
                        Text(RepetitionDraft.weekdayName(weekday)).tag(weekday)
                    }
                }
            }
        }
    }

    private var startSection: some View {
        Section {
            DatePicker(
                isExisting ? "New schedule starts" : "First occurrence",
                selection: $draft.start,
                in: model.todayDay.start(in: .current)...,
                displayedComponents: [.date, .hourAndMinute]
            )
        } footer: {
            if isExisting, !isStopped {
                Text("Earlier days keep the schedule they had, and completed, skipped and moved occurrences stay as they are. If something was already completed today, today keeps the old schedule and the new one begins tomorrow.")
            }
        }
    }

    private var endSection: some View {
        Section("Ends") {
            if Look.isGlow {
                GlowSegments(
                    options: [("Never", .never), ("Date", .onDate), ("After", .afterCount)], selection: $draft.endMode
                )
            } else {
                Picker("Ends", selection: $draft.endMode) {
                    Text("Never").tag(RepetitionDraft.EndMode.never)
                    Text("Date").tag(RepetitionDraft.EndMode.onDate)
                    Text("After").tag(RepetitionDraft.EndMode.afterCount)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("repetition-ends")
            }
            if draft.endMode == .onDate {
                DatePicker(
                    "Last day", selection: $draft.endDate,
                    in: draft.startDay.start(in: .current)...,
                    displayedComponents: .date
                )
            }
            if draft.endMode == .afterCount {
                HStack(spacing: Spacing.m) {
                    stepButton("minus", label: "Fewer times") {
                        draft.count = max(1, draft.count - 1)
                    }
                    Text("\(draft.count) \(draft.count == 1 ? "time" : "times")")
                        .font(TypeScale.headline)
                        .monospacedDigit()
                    stepButton("plus", label: "More times") {
                        draft.count = min(999, draft.count + 1)
                    }
                    Spacer()
                }
            }
            if isExisting, !draft.startsNewSeries, let existingLimit,
               draft.endMode != .afterCount {
                Text("The series still ends after \(existingLimit) times in total, as before. Turn on “Start counting again” below to change that.")
                    .font(TypeScale.caption)
                    .foregroundStyle(Color.secondaryText)
            }
        }
    }

    private var seriesSection: some View {
        Section {
            Toggle("Start counting again", isOn: $draft.startsNewSeries)
        } footer: {
            Text("Counting toward the number of times starts again from zero, and the count above (or no limit) applies. Everything done before is kept, streak included; what was left of the old count is given up.")
        }
    }

    /// Icon-only trio, same positions as everywhere else:
    /// pause/resume · stop · delete (routines). Stop and delete
    /// confirm first; labels live in accessibility only.
    private var existingActions: some View {
        Section {
            HStack(spacing: Spacing.l) {
                iconAction(
                    isPaused ? "play" : "pause",
                    label: isPaused ? "Resume from today" : "Pause from today",
                    tint: isPaused ? .green : .orange,
                    identifier: "repetition-pause"
                ) {
                    if isPaused {
                        run { await model.resumeRepeating(owner) }
                    } else {
                        run { await model.pauseRepeating(owner) }
                    }
                }
                iconAction(
                    "stop", label: "Stop repeating", tint: .red,
                    identifier: "repetition-stop"
                ) {
                    confirmsStop = true
                }
                if case .routine = target {
                    iconAction(
                        "trash", label: "Delete routine to Trash", tint: .red,
                        identifier: "repetition-delete"
                    ) {
                        confirmsDelete = true
                    }
                }
                Spacer()
                if isPaused {
                    Text("PAUSED")
                        .font(TypeScale.mono(11, weight: .semibold))
                        .tracking(2)
                        .foregroundStyle(Color.secondaryText)
                }
            }
            .padding(.vertical, Spacing.xs)
        } footer: {
            Text("Pausing expects nothing from today until you resume; paused days neither add to a streak nor break it, and do not use up the count.")
        }
    }

    private func iconAction(
        _ symbol: String, label: String, tint: Color,
        identifier: String, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(TypeScale.icon(20))
                .frame(width: 52, height: 52)
                .background(Look.isGlow ? Color.clear : Color.pill, in: Circle())
                .foregroundStyle(tint)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
    }

    private var owner: RecordID {
        switch target {
        case .routine(let routine): routine.recordID
        case .task(let task): task.recordID
        case .newRoutine, .capture:
            // Unreachable: existingActions only shows for existing items.
            RecordID(.routine, UUID())
        }
    }

    private func save() {
        guard problems.isEmpty, !isSaving else { return }
        switch target {
        case .capture(_, let onSave):
            onSave(doesNotRepeat ? nil : draft)
            dismiss()
        case .newRoutine:
            run {
                await model.createRoutine(
                    title: title, notes: notes, categoryID: categoryID,
                    durationMinutes: durationMinutes, draft: draft
                )
            }
        case .routine(let routine):
            run {
                await model.updateRoutine(
                    routine, title: title, notes: notes,
                    categoryID: categoryID, durationMinutes: durationMinutes,
                    draft: changesSchedule ? draft : nil
                )
            }
        case .task(let task):
            guard changesSchedule else { return dismiss() }
            run { await model.setTaskRepetition(task.id, draft: draft) }
        }
    }

    private func stop() {
        run { await model.stopRepeating(owner) }
    }

    private func deleteRoutine() {
        guard case .routine(let routine) = target else { return }
        isSaving = true
        Task {
            await model.trashRoutine(routine)
            isSaving = false
            dismiss()
        }
    }

    /// Runs a save that answers with a problem or nil. Success
    /// dismisses; a refusal stays inline, exactly as the core said.
    private func run(_ work: @escaping () async -> String?) {
        guard !isSaving else { return }
        isSaving = true
        problem = nil
        Task {
            let failure = await work()
            isSaving = false
            if let failure {
                problem = failure
            } else {
                dismiss()
            }
        }
    }
}

/// The bookmark ribbon hanging over the week editor's top edge,
/// same V-notch as the routine bookmarks in Areas.
private struct BookmarkRibbon: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY - rect.height * 0.18))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}
