import SwiftUI
import Domain
import Application

/// Today: ambient glow tinted by the selected area, the centered
/// desk page and done ring, area
/// filter pills, and the real lists — overdue, schedule, to do, tomorrow,
/// coming up — with completed tasks in a collapsible drawer.
///
/// The cards live in a ScrollView, because their swipe is a custom
/// drag: exactly four automatic actions (short/long in each direction,
/// no revealed buttons), which native list swipe actions cannot
/// express. The drag engages only on a clearly horizontal start, so
/// vertical drags scroll; a horizontal drag starting on a card acts on
/// the card, and room paging starts from the header, the gaps between
/// cards, or the labelled bar. That arbitration is the part that most
/// needs a device check.
struct TodayRoom: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.settingsSheetPresented) private var settingsPresented
    @Binding var selectedCategoryID: UUID?
    /// Today is the visible room. The swipe peek waits for this (and for
    /// Settings to close) so it is never played off-screen.
    var isActive = true
    /// A new value scrolls to the top: Today was tapped in the bar.
    var home = 0
    /// Settings → Completed section decides where the drawer starts.
    @State private var showsDone = AppSettings.completedExpanded
    @Namespace private var pillNamespace
    private let preferences = AppPreferences()
    /// Small, because the page stays in sight above the lists.
    private static let pageWidth: CGFloat = 136

    var body: some View {
        RoomFrame(title: "Today") {
            VStack(spacing: 0) {
                // Fixed: the desk page and the area pills stay in
                // sight; only the lists below them scroll.
                VStack(alignment: .leading, spacing: Spacing.m) {
                    if Look.isGlow { dayCard } else { header }
                    if !model.categories.isEmpty {
                        filterPills
                    }
                }
                .padding(.horizontal, Spacing.screenInset)
                .padding(.bottom, Spacing.xs)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        if let today = model.today {
                            sections(today)
                        }
                    }
                    .padding(.horizontal, Spacing.screenInset)
                    .padding(.bottom, Spacing.xxl)
                    // A card a swipe removes leaves a gap that closes with a
                    // spring instead of snapping.
                    .animation(Motion.smooth(reduceMotion: reduceMotion), value: model.today)
                }
                .scrollIndicators(.hidden)
                .scrollsToTop(on: home)
            }
            .overlay(alignment: .top) {
                // Only what matters is lit in the Glow design.
                if !Look.isGlow {
                    AmbientGlow(color: glowColor)
                        .offset(y: -90)
                }
            }
        }
    }

    // MARK: Header

    private var glowHex: String? {
        model.category(selectedCategoryID)?.colorHex ?? model.categories.first?.colorHex
    }

    private var glowColor: Color {
        glowHex.map { Color.fill(hex: $0) } ?? .gray
    }

    private var doneCount: Int {
        model.today?.done.filter(matches).count ?? 0
    }

    private var totalCount: Int {
        guard let today = model.today else { return 0 }
        let overdue = today.overdue.filter { item in
            switch item {
            case .task(let row): matches(row)
            case .occurrence(let row): matches(CalendarOccurrence(row))
            }
        }.count
        return doneCount + today.toDo.filter(matches).count + overdue
    }

    private var doneFraction: Double {
        totalCount == 0 ? 0 : Double(doneCount) / Double(totalCount)
    }

    private var donePercent: Int {
        Int((doneFraction * 100).rounded())
    }

    private var overdueCount: Int { model.today?.overdue.count ?? 0 }

    private var dayCard: some View {
        let day = model.todayDay
        let date = day.start(in: .current)
        let late = overdueCount > 0 ? ", \(overdueCount) overdue" : ""
        return GlowDayCard(
            day: day, detail: date.formatted(.dateTime.month(.wide).day()), progress: doneFraction,
            caption: totalCount == 0 ? "Nothing planned" : "\(doneCount) of \(totalCount) done" + late
        )
        .padding(.top, 6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "\(date.formatted(.dateTime.weekday(.wide).month(.wide).day().year())). "
                + "\(donePercent) percent done, \(doneCount) of \(totalCount)" + late
        )
    }

    /// Desk-calendar page for today (option A), centered, with the
    /// circular progress ring outside its bottom-right corner instead of a
    /// ratio. The page matches the Calendar pad: paper gradient,
    /// metallic rings, red weekday, huge Didot day number.
    private var header: some View {
        VStack(alignment: .center, spacing: Spacing.s) {
            deskPage
            if let overdue = model.today?.overdue.count, overdue > 0 {
                Text("\(overdue) overdue")
                    .font(TypeScale.calloutSemibold)
                    .foregroundStyle(Color.overdue)
                    .monospacedDigit()
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(
                        "\(overdue) overdue. \(donePercent) percent done, \(doneCount) of \(totalCount)"
                    )
                    .animation(Motion.number(reduceMotion: reduceMotion), value: doneCount)
            }
        }
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.top, 6)
    }

    /// One desk page showing only today's date. PaperSurface is private
    /// to CalendarRoom, so this is a small local replica using the same
    /// Design tokens.
    private var deskPage: some View {
        let day = model.todayDay
        let date = day.start(in: .current)
        return ZStack(alignment: .top) {
            // Through-paper clips (STEP 5): loop + back leg
            // behind the page, front leg + hole over it.
            deskRings(.behindPaper)
            VStack(spacing: 2) {
                Text(date.formatted(.dateTime.weekday(.wide)).uppercased())
                    .font(TypeScale.captionBold)
                    .tracking(2.2)
                    .foregroundStyle(Color.overdue)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                // Didot (font E): ships with iOS; if unavailable the
                // system font substitutes. No tabular figures, so a
                // fixed centered frame keeps 1- and 2-digit days from
                // shifting the page.
                Text("\(day.day)")
                    .font(TypeScale.display(56))
                    .foregroundStyle(Color.ink)
                    .tracking(-1)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .frame(width: 104, height: 62, alignment: .center)
                Text(date.formatted(.dateTime.month(.wide).year()))
                    .font(TypeScale.caption)
                    .foregroundStyle(Color.secondaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            .padding(.horizontal, 10)
            .frame(width: Self.pageWidth)
            .padding(.top, 18)
            .padding(.bottom, 12)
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
            deskRings(.overPaper)
        }
        // Outside the page, right of its bottom corner: the page stays
        // centered and the ring takes no room on the paper.
        .overlay(alignment: .bottomTrailing) {
            doneRing
                .alignmentGuide(.trailing) { $0[.leading] - Spacing.s }
        }
        // Fixed-width page, Didot hero: cap growth so AX sizes shrink
        // into the page (minimumScaleFactor) instead of bursting it;
        // the label below speaks the full date/percent.
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(date.formatted(.dateTime.weekday(.wide).month(.wide).day().year())). \(donePercent) percent done, \(doneCount) of \(totalCount)")
    }

    /// Circular progress outside the desk page, right of its bottom corner, on a
    /// paper/glass backing disc so it reads on the glow. Fills with a
    /// spring as tasks complete; checkmark when all done. VoiceOver
    /// gets the percent from the header accessibility label.
    private var doneRing: some View {
        ProgressRing(
            progress: doneFraction,
            color: selectedCategoryID == nil
                ? Color.ringGreen
                : glowColor,
            size: 26, lineWidth: 3,
            label: totalCount > 0 && doneCount == totalCount
                ? "\u{2713}" : "\(donePercent)%",
            labelSize: 8
        )
        .padding(2.5)
        .background {
            Circle()
                .fill(.regularMaterial)
                .overlay {
                    Circle().strokeBorder(Color.paperBorder, lineWidth: 1)
                }
                .tokenShadow(.card)
        }
        .accessibilityHidden(true)
    }

    /// Five clips through the desk page (shared `SpiralClips`),
    /// as far apart as on the larger page. Called twice:
    /// behind the paper and over it.
    private func deskRings(
        _ layer: SpiralClips.Layer
    ) -> some View {
        SpiralClips(
            count: 5, layer: layer, horizontalPadding: 12,
            clipWidth: 6, clipHeight: 17, clipOffsetY: -8
        )
        .frame(width: Self.pageWidth)
    }


    // MARK: Filter

    private var filterPills: some View {
        ScrollView(.horizontal) {
            HStack(spacing: Spacing.s) {
                FilterPill(
                    title: "All", isSelected: selectedCategoryID == nil,
                    namespace: pillNamespace
                ) { selectedCategoryID = nil }
                ForEach(model.categories) { category in
                    FilterPill(
                        title: category.name,
                        dotColor: Color.fill(hex: category.colorHex),
                        isSelected: selectedCategoryID == category.id,
                        namespace: pillNamespace
                    ) {
                        selectedCategoryID = selectedCategoryID == category.id ? nil : category.id
                    }
                }
            }
            .padding(.vertical, 2)
        }
        .scrollIndicators(.hidden)
    }

    private func matches(_ row: TaskRow) -> Bool {
        selectedCategoryID == nil || row.task.categoryID == selectedCategoryID
            || model.project(row.task.projectID)?.categoryID == selectedCategoryID
    }

    private func matches(_ occurrence: CalendarOccurrence) -> Bool {
        guard let selectedCategoryID else { return true }
        switch occurrence.owner.kind {
        case .routine:
            return model.routines.first { $0.id == occurrence.owner.id }?.categoryID == selectedCategoryID
        case .task:
            return model.taskRow(occurrence.owner.id).map(matches) ?? false
        default:
            return false
        }
    }

    private func matches(_ entry: Today.Entry) -> Bool {
        switch entry {
        case .event: selectedCategoryID == nil
        case .block(let block, _):
            selectedCategoryID == nil
                || model.taskRow(block.taskID).map(matches) ?? false
                || model.project(block.projectID)?.categoryID == selectedCategoryID
        case .occurrence(let row): matches(CalendarOccurrence(row))
        }
    }

    // MARK: Sections

    @ViewBuilder
    private func sections(_ today: Today) -> some View {
        let overdue = today.overdue.filter { item in
            switch item {
            case .task(let row): matches(row)
            case .occurrence(let row): matches(CalendarOccurrence(row))
            }
        }
        let schedule = today.schedule.filter(matches)
        let toDo = today.toDo.filter(matches)
        let tomorrow = today.tomorrow.filter(matches)
        let comingUp = comingUpRows(today).filter(matches)
        let done = today.done.filter(matches)
        let peekKey = firstSwipeableKey(
            overdue: overdue, schedule: schedule, toDo: toDo,
            tomorrow: tomorrow, comingUp: comingUp
        )

        if overdue.isEmpty && schedule.isEmpty && toDo.isEmpty && tomorrow.isEmpty
            && comingUp.isEmpty && done.isEmpty && today.unreadable.isEmpty {
            emptyState
        }

        section("Overdue", count: overdue.count) {
            ForEach(Array(overdue.enumerated()), id: \.element.cardID) { index, item in
                switch item {
                case .task(let row):
                    TaskCardView(
                        row: row, swipeEnabled: true,
                        peekActive: peekActive(for: "task-\(row.id.uuidString)", peekKey: peekKey)
                    )
                    .staggeredAppear(index: index)
                    .transition(.opacity)
                case .occurrence(let row):
                    OccurrenceCardView(
                        occurrence: CalendarOccurrence(row), swipeEnabled: true,
                        peekActive: peekActive(for: CalendarOccurrence(row).id, peekKey: peekKey)
                    )
                    .staggeredAppear(index: index)
                    .transition(.opacity)
                }
            }
        }
        section("Schedule", count: schedule.count) {
            ForEach(Array(schedule.enumerated()), id: \.element.cardID) { index, entry in
                EntryCardView(
                    entry: entry, swipeEnabled: true,
                    peekActive: peekActive(for: entryKey(entry), peekKey: peekKey)
                )
                .staggeredAppear(index: index)
                .transition(.opacity)
            }
        }
        section("To do", count: toDo.count) {
            ForEach(Array(toDo.enumerated()), id: \.element.id) { index, row in
                TaskCardView(
                    row: row, swipeEnabled: true,
                    peekActive: peekActive(for: "task-\(row.id.uuidString)", peekKey: peekKey)
                )
                .staggeredAppear(index: index)
                .transition(.opacity)
            }
        }
        section("Tomorrow", count: tomorrow.count) {
            ForEach(Array(tomorrow.enumerated()), id: \.element.cardID) { index, entry in
                EntryCardView(
                    entry: entry, swipeEnabled: true,
                    peekActive: peekActive(for: entryKey(entry), peekKey: peekKey)
                )
                .staggeredAppear(index: index)
                .transition(.opacity)
            }
        }
        section("Coming up", count: comingUp.count) {
            ForEach(Array(comingUp.enumerated()), id: \.element.id) { index, row in
                TaskCardView(
                    row: row, swipeEnabled: true,
                    peekActive: peekActive(for: "task-\(row.id.uuidString)", peekKey: peekKey)
                )
                .staggeredAppear(index: index)
                .transition(.opacity)
            }
        }

        if !done.isEmpty {
            completedDrawer(done)
        }
        if !today.unreadable.isEmpty {
            Text("\(today.unreadable.count) repeating items cannot be shown by this version.")
                .font(TypeScale.subhead)
                .foregroundStyle(Color.secondaryText)
        }
    }

    /// The first card a swipe can act on, in reading order, for the
    /// one-time peek. Events and completed tasks are skipped.
    private func firstSwipeableKey(
        overdue: [Today.Overdue], schedule: [Today.Entry], toDo: [TaskRow],
        tomorrow: [Today.Entry], comingUp: [TaskRow]
    ) -> String? {
        for item in overdue {
            switch item {
            case .task(let row): return "task-\(row.id.uuidString)"
            case .occurrence(let row): return CalendarOccurrence(row).id
            }
        }
        for entry in schedule {
            if let key = entryKey(entry) { return key }
        }
        if let row = toDo.first { return "task-\(row.id.uuidString)" }
        for entry in tomorrow {
            if let key = entryKey(entry) { return key }
        }
        if let row = comingUp.first { return "task-\(row.id.uuidString)" }
        return nil
    }

    private func entryKey(_ entry: Today.Entry) -> String? {
        switch entry {
        case .occurrence(let row): CalendarOccurrence(row).id
        case .block(let block, false) where block.taskID != nil: "block-\(block.id.uuidString)"
        default: nil
        }
    }

    private func peekActive(for key: String?, peekKey: String?) -> Bool {
        isActive && !settingsPresented && key != nil && key == peekKey
    }

    /// Settings → Coming up window. The core list is fixed at seven days;
    /// a shorter window filters it, a longer one is built from all tasks
    /// with the same rules (open, not repeating, deadline in the window,
    /// not already planned for today or earlier).
    private func comingUpRows(_ today: Today) -> [TaskRow] {
        let window = preferences.comingUpDays
        if window <= 7 {
            let limit = model.todayDay.adding(days: window)
            return today.comingUp.filter { row in
                row.task.deadline.map { $0.day <= limit } ?? false
            }
        }
        let start = model.todayDay.adding(days: 1)
        let limit = model.todayDay.adding(days: window)
        return model.allTasks
            .filter { row in
                let task = row.task
                guard !task.isCompleted, task.schedule == nil,
                      let deadline = task.deadline,
                      deadline.day >= start, deadline.day <= limit else { return false }
                if let planned = task.plannedDay, planned <= model.todayDay { return false }
                return true
            }
            .sorted {
                ($0.task.deadline?.day ?? limit) < ($1.task.deadline?.day ?? limit)
            }
    }

    /// A section of cards under the mockup's small-caps label.
    @ViewBuilder
    private func section<Content: View>(
        _ title: String, count: Int, @ViewBuilder content: () -> Content
    ) -> some View {
        if count > 0 {
            SectionHeader(title: title, detail: "\(count)")
                .padding(.top, 10)
            if Look.isGlow { GlowGroup(content: content) } else { content() }
        }
    }

    @ViewBuilder
    private func completedDrawer(_ done: [TaskRow]) -> some View {
        Button {
            withAnimation(Motion.smooth(reduceMotion: reduceMotion)) {
                showsDone.toggle()
            }
        } label: {
            HStack(spacing: Spacing.s) {
                Image(systemName: "chevron.right")
                    .font(TypeScale.captionBold)
                    .rotationEffect(.degrees(showsDone ? 90 : 0))
                    // Reduce Motion: the chevron snaps, it does not spin.
                    .animation(reduceMotion ? nil : Motion.snappy(reduceMotion: reduceMotion), value: showsDone)
                Text(Look.isGlow ? "Completed" : "COMPLETED (\(done.count))")
                    .font(Look.isGlow ? TypeScale.subhead : TypeScale.micro)
                    .tracking(Look.isGlow ? 0 : 1.4)
                    .monospacedDigit()
                Spacer()
                if Look.isGlow { Text("\(done.count)").font(TypeScale.caption).monospacedDigit() }
            }
            .foregroundStyle(Color.secondaryText)
            .padding(.horizontal, Look.isGlow ? 6 : 0)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(showsDone ? "Hide completed tasks" : "Show completed tasks")
        .padding(.top, 10)
        if showsDone, Look.isGlow {
            GlowGroup {
                ForEach(done) { TaskCardView(row: $0, swipeEnabled: true) }
            }
            .transition(.opacity)
        } else if showsDone {
            ForEach(done) { row in
                TaskCardView(row: row, swipeEnabled: true)
                    .opacity(0.65)
                    .transition(.opacity)
            }
        }
    }

    /// The shared designed empty state (Surfaces.swift). With an area
    /// filter on, the one action clears it; unfiltered, the + below
    /// is the action, so the state offers none of its own.
    private var emptyState: some View {
        EmptyStateView(
            systemImage: "checkmark.circle",
            headline: selectedCategoryID == nil
                ? "Nothing for today" : "Nothing in this area today",
            subtitle: selectedCategoryID == nil
                ? "No overdue, scheduled or to-do tasks. Tap + below to add one."
                : "This area has nothing for today. Tap + below to add a task, "
                    + "or look at every area.",
            actionTitle: selectedCategoryID == nil ? nil : "Show all areas",
            action: {
                withAnimation(Motion.snappy(reduceMotion: reduceMotion)) {
                    selectedCategoryID = nil
                }
            }
        )
    }
}

// MARK: - Which card is which
//
// By item, never by position: when a card leaves the list, the next one
// must not take over its open sheet or its swipe.

private extension Today.Overdue {
    var cardID: String {
        switch self {
        case .task(let row): "task-\(row.id.uuidString)"
        case .occurrence(let row): CalendarOccurrence(row).id
        }
    }
}

private extension Today.Entry {
    var cardID: String {
        switch self {
        case .event(let event): "event-\(event.id.uuidString)"
        case .block(let block, _): "block-\(block.id.uuidString)"
        case .occurrence(let row): CalendarOccurrence(row).id
        }
    }
}
