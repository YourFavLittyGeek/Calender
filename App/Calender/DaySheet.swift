import SwiftUI
import Domain
import Application

/// Identifiable wrapper so a tapped calendar day can drive
/// `.sheet(item:)`.
struct DaySheetSelection: Identifiable {
    let day: LocalDay
    var id: String { "\(day.year)-\(day.month)-\(day.day)" }
}

/// The day screen: tapping a calendar day opens that date as a desk
/// page — red weekday, Didot day number, month/year, spiral clips,
/// progress ring — with everything on that day below it. Tasks and
/// occurrences keep the four automatic swipe actions; events, work
/// blocks and milestones are plain cards. Swipe left/right (or the
/// chevrons) moves to the next/previous day; swipe down closes.
struct DaySheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var day: LocalDay
    @State private var showsCapture = false
    @State private var dragOffset: CGFloat = 0

    init(day: LocalDay) {
        _day = State(initialValue: day)
    }

    private var reduceAnimation: Bool { reduceMotion || AppSettings.reduceAnimation }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.l) {
                header
                deskPage
                    .frame(maxWidth: .infinity)
                addButton
                content
            }
            .padding(.horizontal, Spacing.screenInset)
            .padding(.top, Spacing.s)
            .padding(.bottom, Spacing.section)
            .offset(x: dragOffset)
        }
        .scrollIndicators(.hidden)
        .background(Color.page.ignoresSafeArea())
        .liveTheme()
        .gesture(daySwipe)
        .sheet(isPresented: $showsCapture) {
            AddTaskSheet(plansToday: false, initialDay: day)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .accessibilityIdentifier("day-sheet")
    }

    // MARK: Header

    private var header: some View {
        HStack {
            Button { move(by: -1) } label: {
                Image(systemName: "chevron.left")
                    .font(TypeScale.icon(15))
                    .foregroundStyle(Color.ink)
                    .frame(width: 38, height: 38)
                    .background(Color.pill, in: Circle())
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Previous day")
            Spacer(minLength: 0)
            if day != model.todayDay {
                Button("Today") {
                    withAnimation(Motion.snappy(reduceMotion: reduceMotion)) {
                        day = model.todayDay
                    }
                }
                .font(TypeScale.subhead.weight(.semibold))
                .foregroundStyle(Color.secondaryText)
                .frame(minHeight: 44)
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
            Button { move(by: 1) } label: {
                Image(systemName: "chevron.right")
                    .font(TypeScale.icon(15))
                    .foregroundStyle(Color.ink)
                    .frame(width: 38, height: 38)
                    .background(Color.pill, in: Circle())
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Next day")
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(TypeScale.icon(14))
                    .foregroundStyle(Color.page)
                    .frame(width: 38, height: 38)
                    .background(Color.ink, in: Circle())
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close day")
            .accessibilityIdentifier("day-sheet-close")
        }
    }

    private func move(by days: Int) {
        withAnimation(Motion.page(reduceMotion: reduceMotion)) {
            day = day.adding(days: days)
            dragOffset = 0
        }
    }

    /// Horizontal swipe turns the desk page to the adjacent day.
    /// Vertical drags belong to the scroll view / sheet dismissal;
    /// card swipes are shorter and engage first on the cards.
    private var daySwipe: some Gesture {
        DragGesture(minimumDistance: 24)
            .onChanged { value in
                guard abs(value.translation.width) > abs(value.translation.height) * 1.6
                else { return }
                dragOffset = reduceAnimation ? 0 : value.translation.width * 0.35
            }
            .onEnded { value in
                let width = value.predictedEndTranslation.width
                if abs(width) > 90,
                   abs(value.translation.width) > abs(value.translation.height) * 1.6 {
                    move(by: width < 0 ? 1 : -1)
                } else {
                    withAnimation(Motion.snappy(reduceMotion: reduceMotion)) {
                        dragOffset = 0
                    }
                }
            }
    }

    // MARK: Desk page

    /// Ring counts only completable items (tasks, occurrences,
    /// milestones) on this day — events and work blocks can never be
    /// completed, so counting them would cap the ring below 100%.
    /// Recomputes whenever the day changes or a swipe completes a
    /// task; ProgressRing animates the change. Empty day = 0%.
    private var doneCount: Int { completedItems.count }
    private var totalCount: Int {
        allItems.filter(\.isCompletable).count
    }

    private var deskPage: some View {
        let date = day.start(in: .current)
        return ZStack(alignment: .top) {
            VStack(spacing: 2) {
                Text(date.formatted(.dateTime.weekday(.wide)).uppercased())
                    .font(TypeScale.caption.weight(.bold))
                    .tracking(2.2)
                    .foregroundStyle(Color.overdue)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text("\(day.day)")
                    .font(TypeScale.display(88))
                    .foregroundStyle(Color.ink)
                    .tracking(-1)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .frame(width: 160, height: 108, alignment: .center)
                Text(date.formatted(.dateTime.month(.wide).year()))
                    .font(TypeScale.caption)
                    .foregroundStyle(Color.secondaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                if day == model.todayDay {
                    Text("TODAY")
                        .font(TypeScale.micro)
                        .tracking(1.6)
                        .foregroundStyle(Color.overdue)
                        .padding(.top, 2)
                }
            }
            .frame(width: 212)
            .padding(.horizontal, 10)
            .padding(.top, 22)
            .padding(.bottom, 56)
            .background {
                RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                    .fill(LinearGradient(
                        colors: [Color.paperTop, Color.paperBottom],
                        startPoint: .top, endPoint: .bottom
                    ))
            }
            .overlay {
                RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                    .strokeBorder(Color.paperBorder, lineWidth: 1)
            }
            .overlay(alignment: .top) {
                LinearGradient(
                    colors: [Color.white.opacity(0.55), Color.white.opacity(0)],
                    startPoint: .top, endPoint: .bottom
                )
                .frame(height: 12)
                .clipShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
                .allowsHitTesting(false)
            }
            .tokenShadow(.pad)
            .overlay(alignment: .bottomTrailing) { doneRing }
            SpiralClips(
                count: 8, horizontalPadding: 14,
                clipWidth: 6, clipHeight: 17, clipOffsetY: -8
            )
            .frame(width: 232)
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "\(date.formatted(.dateTime.weekday(.wide).month(.wide).day().year())). "
            + "\(openItems.count) open, \(doneCount) done"
        )
    }

    private var doneRing: some View {
        ProgressRing(
            progress: totalCount == 0 ? 0 : Double(doneCount) / Double(totalCount),
            color: Color(red: 0.18, green: 0.70, blue: 0.42),
            size: 36, lineWidth: 4,
            label: totalCount > 0 && doneCount == totalCount
                ? "\u{2713}"
                : "\(totalCount == 0 ? 0 : Int((Double(doneCount) / Double(totalCount) * 100).rounded()))%",
            labelSize: 10
        )
        .padding(4)
        .background {
            Circle()
                .fill(.regularMaterial)
                .overlay { Circle().strokeBorder(Color.paperBorder, lineWidth: 1) }
                .tokenShadow(.card)
        }
        .padding(.trailing, 10)
        .padding(.bottom, 10)
        .accessibilityHidden(true)
    }

    // MARK: Add

    private var addButton: some View {
        let label = day.start(in: .current)
            .formatted(.dateTime.month(.abbreviated).day())
        return Button {
            showsCapture = true
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "plus")
                    .font(TypeScale.subhead.weight(.semibold))
                Text("Add task on \(label)")
                    .font(TypeScale.subhead.weight(.medium))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(Color.secondaryText)
            .frame(maxWidth: .infinity)
            .frame(minHeight: 46)
            .overlay {
                RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
                    .strokeBorder(
                        Color.secondaryText.opacity(0.4),
                        style: StrokeStyle(lineWidth: 1.2, dash: [5, 4])
                    )
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("day-sheet-add")
        .accessibilityLabel("Add task on \(day.text)")
    }

    // MARK: Items

    private enum DayItem: Identifiable {
        case task(TaskRow)
        case block(ScheduledWorkBlock)
        case event(CalendarEventSnapshot)
        case occurrence(CalendarOccurrence)
        case milestone(Milestone, Project?)
        case appleEvent(AppleCalendarEvent)

        var id: String {
            switch self {
            case .task(let row): "task-\(row.id)"
            case .block(let block): "block-\(block.id)"
            case .event(let event): "event-\(event.id)"
            case .occurrence(let occurrence): "occurrence-\(occurrence.id)"
            case .milestone(let milestone, _): "milestone-\(milestone.id)"
            case .appleEvent(let event): "apple-\(event.id)"
            }
        }

        var isCompleted: Bool {
            switch self {
            case .task(let row): row.task.isCompleted
            case .occurrence(let occurrence): occurrence.isCompleted
            case .milestone(let milestone, _): milestone.isCompleted
            case .block, .event, .appleEvent: false
            }
        }

        var isCompletable: Bool {
            switch self {
            case .task, .occurrence, .milestone: true
            case .block, .event, .appleEvent: false
            }
        }
    }

    /// Same membership as the Calendar pad's day list: timed items
    /// first in time order, then untimed. A task shown by its work
    /// block is not repeated unless it is also due that day.
    private var allItems: [DayItem] {
        var timed: [(Date, DayItem)] = []
        var untimed: [DayItem] = []
        let blockedTaskIDs = Set(
            model.workBlocks
                .filter { LocalDay(containing: $0.startDate, in: .current) == day }
                .compactMap(\.taskID)
        )
        for row in model.allTasks
        where row.task.plannedDay == day || row.task.deadline?.day == day {
            if blockedTaskIDs.contains(row.id), row.task.deadline?.day != day { continue }
            untimed.append(.task(row))
        }
        for block in model.workBlocks
        where LocalDay(containing: block.startDate, in: .current) == day {
            timed.append((block.startDate, .block(block)))
        }
        for event in model.events {
            switch event.timing {
            case .timed(let start, _):
                if LocalDay(containing: start, in: .current) == day {
                    timed.append((start, .event(event)))
                }
            case .allDay(let first, let last):
                if day >= first, day <= last { untimed.append(.event(event)) }
            }
        }
        for occurrence in model.occurrenceRows
        where LocalDay(containing: occurrence.effectiveDate, in: .current) == day {
            timed.append((occurrence.effectiveDate, .occurrence(occurrence)))
        }
        for milestone in model.milestones where milestone.targetDay == day {
            untimed.append(.milestone(milestone, model.project(milestone.projectID)))
        }
        for event in model.appleEvents where event.days().contains(day) {
            if event.isAllDay {
                untimed.append(.appleEvent(event))
            } else {
                timed.append((max(event.start, day.start(in: .current)), .appleEvent(event)))
            }
        }
        return timed.sorted { $0.0 < $1.0 }.map(\.1) + untimed
    }

    private var openItems: [DayItem] { allItems.filter { !$0.isCompleted } }
    private var completedItems: [DayItem] { allItems.filter(\.isCompleted) }

    @ViewBuilder
    private var content: some View {
        if allItems.isEmpty {
            EmptyStateView(
                systemImage: "calendar",
                headline: "Nothing on this day",
                subtitle: "No tasks, routines or events. Add one and it lands on \(day.shortText).",
                actionTitle: "Add task"
            ) { showsCapture = true }
            .frame(maxWidth: .infinity)
            .padding(.vertical, Spacing.l)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(
                    title: day == model.todayDay ? "Today" : day.shortText,
                    detail: "\(openItems.count) open"
                )
                ForEach(openItems) { item in
                    itemView(item)
                }
                if !completedItems.isEmpty {
                    SectionHeader(title: "Completed", detail: "\(completedItems.count)")
                        .padding(.top, Spacing.s)
                    ForEach(completedItems) { item in
                        itemView(item)
                    }
                }
            }
            .animation(Motion.smooth(reduceMotion: reduceMotion), value: day)
        }
    }

    @ViewBuilder
    private func itemView(_ item: DayItem) -> some View {
        switch item {
        case .task(let row):
            TaskCardView(row: row, swipeEnabled: true)
        case .occurrence(let occurrence):
            OccurrenceCardView(occurrence: occurrence, swipeEnabled: true)
        case .block(let block):
            plainCard(
                title: block.title,
                detail: block.startDate.rangeText(to: block.endDate),
                symbol: "clock",
                colorHex: model.project(block.projectID)?.colorHex
            )
        case .event(let event):
            plainCard(
                title: event.title,
                detail: eventDetail(event),
                symbol: "calendar",
                colorHex: nil
            )
        case .milestone(let milestone, let project):
            plainCard(
                title: milestone.title,
                detail: project.map { "Milestone · \($0.title)" } ?? "Milestone",
                symbol: "diamond.fill",
                colorHex: nil,
                isMilestone: true,
                isDone: milestone.isCompleted
            )
        case .appleEvent(let event):
            plainCard(
                title: event.title,
                detail: "Apple Calendar · \(event.calendarTitle) · "
                    + (event.isAllDay ? "All day" : event.start.rangeText(to: event.end)),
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
        colorHex: String?, isMilestone: Bool = false, isDone: Bool = false
    ) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .foregroundStyle(
                    isMilestone ? Color.milestone
                        : colorHex.map(Color.text(hex:)) ?? Color.secondaryText
                )
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(TypeScale.body.weight(.medium))
                    .strikethrough(isDone)
                    .foregroundStyle(isDone ? Color.secondaryText : Color.ink)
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
