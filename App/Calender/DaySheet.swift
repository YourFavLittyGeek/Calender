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
/// cards. Completed sits in its own section. The +
/// in the corner adds to this day.
/// The ring recomputes from the live items, so completing a
/// task here moves it at once.
struct DaySheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var day: LocalDay
    /// From the empty day's own button; the + presents its sheets itself.
    @State private var adding: AddChoice?

    init(day: LocalDay) {
        _day = State(initialValue: day)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.l) {
                if Look.isGlow {
                    GlowBackButton(title: "Calendar") { dismiss() }
                        .accessibilityLabel("Back to Calendar")
                        .accessibilityIdentifier("day-sheet-close")
                    dayCard
                    glowNav
                } else {
                    backButton
                    header
                    dayNav
                }
                content
            }
            .padding(.horizontal, Spacing.screenInset)
            .padding(.top, Spacing.s)
            // Clear of the + button.
            .padding(.bottom, 88)
        }
        .scrollIndicators(.hidden)
        .background(PageBackground())
        .smartAddCorner(AddChoice.all(first: .day(day), day: day))
        .liveTheme()
        .sheet(item: $adding) { AddChoiceSheet(choice: $0) }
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

    // MARK: In the Glow design

    private var dayCard: some View {
        let date = day.start(in: .current)
        let isThisYear = day.year == model.todayDay.year
        let format = Date.FormatStyle.dateTime.month(.wide).day()
        let text = date.formatted(isThisYear ? format : format.year())
        let percent = Int((progress * 100).rounded())
        return GlowDayCard(
            day: day, detail: day == model.todayDay ? "\(text), today" : text, progress: progress,
            caption: totalCount == 0 ? "No tasks" : "\(openCount) open, \(doneCount) done", side: 106
        )
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isHeader)
        .accessibilityLabel(
            "\(date.formatted(.dateTime.weekday(.wide).month(.wide).day().year())), "
                + "\(percent) percent, \(openCount) open, \(doneCount) done"
        )
    }

    private var glowNav: some View {
        HStack(spacing: 0) {
            glowNavButton(name(of: day.adding(days: -1)), before: "chevron.left", label: "Previous day") { move(by: -1) }
            Spacer(minLength: 0)
            glowNavButton("Today", label: "Go to today") {
                withAnimation(Motion.page(reduceMotion: reduceMotion)) { day = model.todayDay }
            }
            Spacer(minLength: 0)
            glowNavButton(name(of: day.adding(days: 1)), after: "chevron.right", label: "Next day") { move(by: 1) }
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    private func name(of day: LocalDay) -> String {
        day.start(in: .current).formatted(.dateTime.weekday(.wide))
    }

    private func glowNavButton(
        _ title: String, before: String? = nil, after: String? = nil, label: String, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let before { Image(systemName: before).font(TypeScale.icon(12)) }
                Text(title).font(TypeScale.subheadSemibold).lineLimit(1)
                if let after { Image(systemName: after).font(TypeScale.icon(12)) }
            }
            .foregroundStyle(Color.secondaryText)
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
        }
        .buttonStyle(GlowFlatButtonStyle(radius: 15))
        .accessibilityLabel(label)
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

    // MARK: Items

    private var allItems: [DayItem] { model.dayItems(on: day) }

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
            ) { adding = .day(day) }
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
                rows(openItems)
                if !completedItems.isEmpty {
                    SectionHeader(
                        title: "Completed",
                        detail: "\(completedItems.count)"
                    )
                    .padding(.top, Spacing.s)
                    rows(completedItems)
                }
            }
            .animation(
                Motion.smooth(reduceMotion: reduceMotion), value: day
            )
        }
    }

    @ViewBuilder
    private func rows(_ items: [DayItem]) -> some View {
        if !Look.isGlow {
            ForEach(items) { itemView($0) }
        } else if !items.isEmpty {
            GlowGroup {
                ForEach(items) { itemView($0) }
            }
        }
    }

    @ViewBuilder
    private func itemView(_ item: DayItem) -> some View {
        switch item {
        case .task(let row):
            TaskCardView(row: row, listedOn: Look.isGlow ? day : nil, swipeEnabled: true)
        case .timedTask(let row, let block):
            TaskCardView(row: row, block: block, listedOn: Look.isGlow ? day : nil, swipeEnabled: true)
        case .occurrence(let occurrence):
            OccurrenceCardView(occurrence: occurrence, swipeEnabled: true, listedOn: day)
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
        .padding(.horizontal, Look.isGlow ? 0 : Spacing.cardPadding)
        .padding(.vertical, Spacing.m)
        .cardSurface(radius: Radius.card)
        .accessibilityElement(children: .combine)
    }
}

/// An event created in Calender (a manual work block). A tap opens it, and
/// the swipes are its own: there is nothing to complete about an event.
/// External events never get this card; they are read-only.
struct EventBlockCard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.isRowInCard) private var isRowInCard
    let block: ScheduledWorkBlock
    @State private var showsEditor = false
    @State private var showsReschedule = false
    /// Chosen in the sheet, and used once it has closed, so that a problem can appear.
    @State private var pickedDay: LocalDay?

    private var plan: SwipePlan { .event(block, at: model.now) }

    var body: some View {
        card
            .sheet(isPresented: $showsEditor) {
                AddItemSheet(editing: block)
                    .environment(\.isRowInCard, false)
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
            }
            .sheet(isPresented: $showsReschedule, onDismiss: {
                guard let day = pickedDay else { return }
                pickedDay = nil
                Task { await model.moveEvent(block, to: day) }
            }) {
                RescheduleSheet(title: block.title, initialDay: model.todayDay.adding(days: 1)) { pickedDay = $0 }
                    .environment(\.isRowInCard, false)
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            }
    }

    private var card: some View {
        TodaySwipeCard(
            title: block.title, plan: plan,
            resolve: resolve,
            menuKinds: [.edit, .moveDay, .rescheduleTomorrow, .reschedulePicker, .delete]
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
            .padding(.horizontal, isRowInCard ? 0 : Spacing.cardPadding)
            .padding(.vertical, Spacing.m)
            .cardSurface(radius: Radius.card)
            .contentShape(Rectangle())
            .onTapGesture { if !HoldMenu.isOpen { showsEditor = true } }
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
        case .moveDay:
            plan.day.map { day in
                let words = SwipeDayWords(day, today: model.todayDay)
                return ResolvedSwipeAction(
                    kind: kind, dedupeKey: words.dedupeKey,
                    title: "Move to \(words.name)", shortTitle: words.name,
                    accessibilityTitle: "Move \(block.title) to \(words.name)",
                    symbol: words.symbol, swipeSymbol: words.symbol,
                    tint: kind.tint, isDestructive: false
                ) {
                    Task { await model.moveEvent(block, to: day) }
                }
            }
        case .edit:
            ResolvedSwipeAction(
                kind: kind, dedupeKey: "event-edit",
                title: "Edit…", shortTitle: "Edit",
                accessibilityTitle: "Edit \(block.title)",
                symbol: kind.symbol, swipeSymbol: kind.swipeSymbol,
                tint: kind.tint, isDestructive: false
            ) {
                showsEditor = true
            }
        case .reschedulePicker:
            ResolvedSwipeAction(
                kind: kind, dedupeKey: "event-day",
                title: "Move…", shortTitle: "Move",
                accessibilityTitle: "Move \(block.title) to a chosen day",
                symbol: kind.symbol, swipeSymbol: kind.swipeSymbol,
                tint: kind.tint, isDestructive: false
            ) {
                showsReschedule = true
            }
        case .rescheduleTomorrow where !model.isTomorrow(block):
            ResolvedSwipeAction(
                kind: kind, dedupeKey: kind.rawValue,
                title: "Move to Tomorrow", shortTitle: "Tomorrow",
                accessibilityTitle: "Move \(block.title) to tomorrow",
                symbol: kind.symbol, swipeSymbol: kind.swipeSymbol,
                tint: kind.tint, isDestructive: false
            ) {
                Task { await model.moveEvent(block, to: model.todayDay.adding(days: 1)) }
            }
        case .delete:
            ResolvedSwipeAction(
                kind: kind, dedupeKey: "event-delete",
                title: "Delete", shortTitle: "Delete",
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
