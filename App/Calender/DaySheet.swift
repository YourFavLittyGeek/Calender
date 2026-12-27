import SwiftUI
import Domain
import Application

/// Identifiable wrapper so a tapped calendar day can drive
/// `.sheet(item:)`.
struct DaySheetSelection: Identifiable {
    let day: LocalDay
    var id: String { "\(day.year)-\(day.month)-\(day.day)" }
}

/// The day summary (flow mockup): pressing a calendar date
/// lands here — red weekday, month and day, year · open · done,
/// the day's progress ring at the right (% centred, a check at
/// 100%), Prev / Today / Next, then everything on that day.
/// Tasks and occurrences keep the four automatic swipe actions;
/// events created here (work blocks) swipe right for tomorrow
/// and long-right for Trash; external events are read-only
/// cards. Completed sits in its own section. The + Add bar
/// inside opens the Event|Task sheet pre-dated to this day.
/// The ring recomputes from the live items, so completing a
/// task here moves it at once.
struct DaySheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var day: LocalDay
    @State private var showsAdd = false

    init(day: LocalDay) {
        _day = State(initialValue: day)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.l) {
                backButton
                header
                dayNav
                content
            }
            .padding(.horizontal, Spacing.screenInset)
            .padding(.top, Spacing.s)
            .padding(.bottom, Spacing.section)
        }
        .scrollIndicators(.hidden)
        .background(Color.page.ignoresSafeArea())
        .liveTheme()
        .safeAreaInset(edge: .bottom, spacing: 0) { addBar.coversListBelow() }
        .sheet(isPresented: $showsAdd) {
            // Pre-dated: the task's date and the event's
            // starts/ends open on this day.
            AddItemSheet(initialDay: day)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
        .accessibilityIdentifier("day-sheet")
    }

    // MARK: Header

    private var backButton: some View {
        Button { dismiss() } label: {
            HStack(spacing: 2) {
                Image(systemName: "chevron.left")
                    .font(TypeScale.icon(16))
                Text("Calendar")
                    .font(.system(size: 15))
            }
            .foregroundStyle(Color.ink)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Back to Calendar")
        .accessibilityIdentifier("day-sheet-close")
    }

    /// Ring counts only completable items (tasks and
    /// occurrences) on this day — events can never be
    /// completed, so counting them would cap the ring below
    /// 100%. Empty day = 0%.
    ///
    /// Each once: a task with two times that day is one task.
    private func count(_ items: [DayItem]) -> Int {
        Set(items.compactMap(\.completableID)).count
    }
    private var doneCount: Int { count(completedItems) }
    private var openCount: Int { count(openItems) }
    private var totalCount: Int { count(allItems) }
    private var progress: Double {
        totalCount == 0 ? 0 : Double(doneCount) / Double(totalCount)
    }

    /// The day as a page torn from the pad (STEP 5): paper
    /// header with the pad's eleven clips through it — back
    /// legs behind the page, front legs over it into their
    /// holes (shared `SpiralClips`). The sheet previously had
    /// no paper/clips; count matches the pad it came from.
    private var header: some View {
        ZStack(alignment: .top) {
            SpiralClips(count: 11, layer: .behindPaper)
            headerContent
                .padding(.horizontal, 16)
                .padding(.top, 20)
                .padding(.bottom, 16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background {
                    RoundedRectangle(
                        cornerRadius: Radius.card, style: .continuous
                    )
                    .fill(LinearGradient(
                        colors: [Color.paperTop, Color.paperBottom],
                        startPoint: .top, endPoint: .bottom
                    ))
                }
                .overlay {
                    RoundedRectangle(
                        cornerRadius: Radius.card, style: .continuous
                    )
                    .strokeBorder(Color.paperBorder, lineWidth: 1)
                }
                .tokenShadow(.pad)
            SpiralClips(count: 11, layer: .overPaper)
        }
    }

    private var headerContent: some View {
        let date = day.start(in: .current)
        return HStack(alignment: .bottom, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(
                    date.formatted(.dateTime.weekday(.wide)).uppercased()
                        + (day == model.todayDay ? " · TODAY" : "")
                )
                .font(.system(size: 15, weight: .semibold))
                .tracking(0.6)
                .foregroundStyle(
                    Color(red: 1, green: 0.27, blue: 0.23)
                )
                .lineLimit(1)
                Text(
                    date.formatted(.dateTime.month(.wide).day())
                )
                .font(.system(size: 40, weight: .bold))
                .tracking(-0.8)
                .foregroundStyle(Color.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .accessibilityAddTraits(.isHeader)
                Text(
                    "\(day.year) · \(openCount) open"
                        + " · \(doneCount) done"
                )
                .font(TypeScale.subhead)
                .foregroundStyle(Color.secondaryText)
                .monospacedDigit()
            }
            Spacer(minLength: 0)
            ProgressRing(
                progress: progress,
                color: progress >= 1 && totalCount > 0
                    ? Color(red: 0.18, green: 0.62, blue: 0.36)
                    : Color.ink,
                size: 58, lineWidth: 3.4,
                label: totalCount > 0 && doneCount == totalCount
                    ? "\u{2713}"
                    : "\(Int((progress * 100).rounded()))%",
                labelSize: 13
            )
            .accessibilityLabel(
                "Day progress, \(Int((progress * 100).rounded())) percent, "
                    + "\(openCount) open, \(doneCount) done"
            )
        }
        .animation(
            Motion.smooth(reduceMotion: reduceMotion), value: day
        )
    }

    private var dayNav: some View {
        HStack(spacing: 8) {
            navButton("Prev", symbol: "chevron.left", leading: true) {
                move(by: -1)
            }
            navButton("Today", symbol: nil, leading: true) {
                withAnimation(Motion.page(reduceMotion: reduceMotion)) {
                    day = model.todayDay
                }
            }
            navButton("Next", symbol: "chevron.right", leading: false) {
                move(by: 1)
            }
        }
    }

    private func navButton(
        _ title: String, symbol: String?, leading: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let symbol, leading {
                    Image(systemName: symbol)
                        .font(TypeScale.icon(15))
                }
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                if let symbol, !leading {
                    Image(systemName: symbol)
                        .font(TypeScale.icon(15))
                }
            }
            .foregroundStyle(Color.ink)
            .frame(maxWidth: .infinity)
            .frame(minHeight: 40)
            .background(Color.card, in: Capsule())
            .overlay {
                Capsule().strokeBorder(Color.hairline, lineWidth: 1)
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            title == "Prev" ? "Previous day"
                : title == "Next" ? "Next day" : "Go to today"
        )
    }

    private func move(by days: Int) {
        withAnimation(Motion.page(reduceMotion: reduceMotion)) {
            day = day.adding(days: days)
        }
    }

    // MARK: Add

    /// The mockup's + Add bar, inside the summary: opens the
    /// Event|Task sheet pre-dated to this day.
    private var addBar: some View {
        Button {
            showsAdd = true
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "plus")
                    .font(TypeScale.icon(16))
                Text("Add")
                    .font(.system(size: 16, weight: .semibold))
            }
            .foregroundStyle(Color.page)
            .frame(maxWidth: .infinity)
            .frame(minHeight: 50)
            .background(Color.ink, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, Spacing.screenInset)
        .padding(.top, 8)
        .padding(.bottom, 10)
        .accessibilityLabel("Add task or event on \(day.text)")
        .accessibilityIdentifier("day-sheet-add")
    }

    // MARK: Items

    private enum DayItem: Identifiable {
        case task(TaskRow)
        /// A task at its booked time: completable like any task.
        case timedTask(TaskRow, ScheduledWorkBlock)
        case block(ScheduledWorkBlock)
        case event(CalendarEventSnapshot)
        case occurrence(CalendarOccurrence)
        case appleEvent(AppleCalendarEvent)

        var id: String {
            switch self {
            case .task(let row): "task-\(row.id)"
            case .timedTask(_, let block), .block(let block): "block-\(block.id)"
            case .event(let event): "event-\(event.id)"
            case .occurrence(let occurrence): "occurrence-\(occurrence.id)"
            case .appleEvent(let event): "apple-\(event.id)"
            }
        }

        var isCompleted: Bool {
            switch self {
            case .task(let row), .timedTask(let row, _): row.task.isCompleted
            case .occurrence(let occurrence): occurrence.isCompleted
            case .block, .event, .appleEvent: false
            }
        }

        /// What completing this item completes; nil for events.
        var completableID: String? {
            switch self {
            case .task(let row), .timedTask(let row, _): "task-\(row.id)"
            case .occurrence: id
            case .block, .event, .appleEvent: nil
            }
        }
    }

    /// Same membership as the Calendar pad's day list: timed
    /// items first in time order, then untimed. A task shown at
    /// its booked time is not repeated. An all-day (or multi-day) block belongs to
    /// every day it covers.
    private var allItems: [DayItem] {
        var timed: [(Date, DayItem)] = []
        var untimed: [DayItem] = []
        let blockedTaskIDs = Set(
            model.workBlocks
                .filter { $0.covers(day) }
                .compactMap(\.taskID)
        )
        for row in model.allTasks
        where row.task.plannedDay == day || row.task.deadline?.day == day {
            if blockedTaskIDs.contains(row.id) { continue }
            untimed.append(.task(row))
        }
        for block in model.workBlocks where block.covers(day) {
            // A repeating task is completed by its occurrence, not here.
            let item: DayItem = if let row = model.taskRow(block.taskID), row.task.schedule == nil {
                .timedTask(row, block)
            } else {
                .block(block)
            }
            if block.isAllDaySpan {
                untimed.append(item)
            } else {
                timed.append((
                    max(block.startDate, day.start(in: .current)),
                    item
                ))
            }
        }
        for event in model.events {
            switch event.timing {
            case .timed(let start, _):
                if LocalDay(containing: start, in: .current) == day {
                    timed.append((start, .event(event)))
                }
            case .allDay(let first, let last):
                if day >= first, day <= last {
                    untimed.append(.event(event))
                }
            }
        }
        for occurrence in model.occurrenceRows
        where LocalDay(containing: occurrence.effectiveDate, in: .current) == day {
            timed.append((occurrence.effectiveDate, .occurrence(occurrence)))
        }
        for event in model.appleEvents where event.days().contains(day) {
            if event.isAllDay {
                untimed.append(.appleEvent(event))
            } else {
                timed.append((
                    max(event.start, day.start(in: .current)),
                    .appleEvent(event)
                ))
            }
        }
        return timed.sorted { $0.0 < $1.0 }.map(\.1) + untimed
    }

    private var openItems: [DayItem] {
        allItems.filter { !$0.isCompleted }
    }
    private var completedItems: [DayItem] {
        allItems.filter(\.isCompleted)
    }

    @ViewBuilder
    private var content: some View {
        if allItems.isEmpty {
            EmptyStateView(
                systemImage: "calendar",
                headline: "Nothing on this day",
                subtitle: "No tasks, routines or events. Add one and it lands on \(day.shortText).",
                actionTitle: "Add"
            ) { showsAdd = true }
            .frame(maxWidth: .infinity)
            .padding(.vertical, Spacing.l)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                if openItems.isEmpty {
                    Text("All done for this day.")
                        .font(TypeScale.subhead)
                        .foregroundStyle(Color.secondaryText)
                        .padding(.vertical, 6)
                }
                ForEach(openItems) { item in
                    itemView(item)
                }
                if !completedItems.isEmpty {
                    SectionHeader(
                        title: "Completed",
                        detail: "\(completedItems.count)"
                    )
                    .padding(.top, Spacing.s)
                    ForEach(completedItems) { item in
                        itemView(item)
                    }
                }
            }
            .animation(
                Motion.smooth(reduceMotion: reduceMotion), value: day
            )
        }
    }

    @ViewBuilder
    private func itemView(_ item: DayItem) -> some View {
        switch item {
        case .task(let row):
            TaskCardView(row: row, swipeEnabled: true)
        case .timedTask(let row, let block):
            TaskCardView(row: row, block: block, swipeEnabled: true)
        case .occurrence(let occurrence):
            OccurrenceCardView(occurrence: occurrence, swipeEnabled: true)
        case .block(let block):
            EventBlockCard(block: block)
        case .event(let event):
            plainCard(
                title: event.title,
                detail: eventDetail(event),
                symbol: "calendar",
                colorHex: nil
            )
        case .appleEvent(let event):
            plainCard(
                title: event.title,
                detail: "Apple Calendar · \(event.calendarTitle) · "
                    + (event.isAllDay
                        ? "All day" : event.start.rangeText(to: event.end)),
                symbol: "calendar",
                colorHex: event.colorHex
            )
        }
    }

    private func eventDetail(_ event: CalendarEventSnapshot) -> String {
        if case .timed(let start, let end) = event.timing {
            return start.rangeText(to: end)
        }
        return "All day"
    }

    private func plainCard(
        title: String, detail: String, symbol: String,
        colorHex: String?
    ) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(TypeScale.icon(20))
                .foregroundStyle(
                    colorHex.map(Color.text(hex:)) ?? Color.secondaryText
                )
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(TypeScale.bodyMedium)
                    .foregroundStyle(Color.ink)
                    .lineLimit(2)
                    .truncationMode(.tail)
                Text(detail)
                    .font(TypeScale.subhead)
                    .foregroundStyle(Color.secondaryText)
                    .monospacedDigit()
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .minimumScaleFactor(0.85)
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Spacing.cardPadding)
        .padding(.vertical, Spacing.m)
        .cardSurface(radius: Radius.card)
        .accessibilityElement(children: .combine)
    }
}

/// An event created in Calender (a manual work block), as a
/// card with the swipe actions that honestly apply to it:
/// right short moves it to tomorrow, right long sends it to
/// Trash (both with Undo). Complete/Focus do not apply to an
/// event, so those slots are inert on this card. External
/// events never get this card — they are read-only.
struct EventBlockCard: View {
    @Environment(AppModel.self) private var model
    let block: ScheduledWorkBlock

    var body: some View {
        TodaySwipeCard(
            resolve: resolve,
            menuKinds: [.rescheduleTomorrow, .delete]
        ) {
            HStack(spacing: 12) {
                Image(systemName: "calendar")
                    .font(TypeScale.icon(20))
                    .foregroundStyle(
                        model.project(block.projectID).map {
                            Color.text(hex: $0.colorHex)
                        } ?? Color.secondaryText
                    )
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 3) {
                    Text(block.title)
                        .font(TypeScale.bodyMedium)
                        .foregroundStyle(Color.ink)
                        .lineLimit(2)
                        .truncationMode(.tail)
                    Text(detail)
                        .font(TypeScale.subhead)
                        .foregroundStyle(Color.secondaryText)
                        .monospacedDigit()
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .minimumScaleFactor(0.85)
                }
                .frame(
                    minWidth: 0, maxWidth: .infinity,
                    alignment: .leading
                )
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Spacing.cardPadding)
            .padding(.vertical, Spacing.m)
            .cardSurface(radius: Radius.card)
            // Combine inside the swipe card, so its VoiceOver
            // actions (tomorrow / delete) stay attached outside.
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(block.title), \(detail)")
        }
    }

    private var detail: String {
        var parts = [block.detailText]
        if let project = model.project(block.projectID) {
            parts.append(project.title)
        }
        return parts.joined(separator: " · ")
    }

    private func resolve(
        _ kind: SwipeActionKind
    ) -> ResolvedSwipeAction? {
        switch kind {
        case .rescheduleTomorrow where !model.isTomorrow(block):
            ResolvedSwipeAction(
                kind: kind, dedupeKey: "event-tomorrow",
                title: "Move to Tomorrow", shortTitle: "Tomorrow",
                accessibilityTitle: "Move \(block.title) to tomorrow",
                symbol: kind.symbol, swipeSymbol: kind.swipeSymbol,
                tint: kind.tint, isDestructive: false
            ) {
                Task { await model.moveEventToTomorrow(block) }
            }
        case .delete:
            ResolvedSwipeAction(
                kind: kind, dedupeKey: "event-delete",
                title: "Delete (Trash)", shortTitle: "Delete",
                accessibilityTitle: "Delete \(block.title) to Trash",
                symbol: kind.symbol, swipeSymbol: kind.swipeSymbol,
                tint: kind.tint, isDestructive: true
            ) {
                Task { await model.trashEvent(block) }
            }
        default:
            nil
        }
    }
}
