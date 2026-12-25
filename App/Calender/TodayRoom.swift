import SwiftUI
import Domain
import Application

/// Today: ambient glow tinted by the selected area, the done ratio, area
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
    /// Settings → Completed section decides where the drawer starts.
    @State private var showsDone = AppSettings.completedExpanded
    @Namespace private var pillNamespace
    private var preferences = AppPreferences()

    var body: some View {
        RoomFrame(title: "Today") {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    header
                        .padding(.top, 8)
                    if !model.categories.isEmpty {
                        filterPills
                    }
                    if let today = model.today {
                        sections(today)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 24)
                // A card a swipe removes leaves a gap that closes with a
                // spring instead of snapping.
                .animation(Motion.smooth(reduceMotion: reduceMotion), value: model.today)
            }
            .scrollIndicators(.hidden)
            .overlay(alignment: .top) {
                AmbientGlow(color: glowColor)
                    .offset(y: -90)
            }
        }
    }

    // MARK: Header

    private var glowHex: String? {
        model.category(selectedCategoryID)?.colorHex ?? model.categories.first?.colorHex
    }

    private var glowColor: Color {
        glowHex.map(Color.fill(hex:)) ?? .gray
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

    private var header: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(Date().formatted(.dateTime.weekday(.wide).day().month(.wide)).uppercased())
                    .font(.caption.monospaced().weight(.semibold))
                    .tracking(1.4)
                    .foregroundStyle(.secondary)
                if let workload = model.today?.workload, workload.planned > 0 || workload.available != nil {
                    Text(workloadText(workload))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                } else {
                    Text("What matters today, in one place.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            VStack(spacing: 2) {
                HStack(spacing: 1) {
                    OdometerNumber(value: Double(doneCount))
                    Text("/\(totalCount)")
                }
                .font(.headline.monospaced())
                .monospacedDigit()
                Text("DONE")
                    .font(.caption2.monospaced())
                    .tracking(1.2)
                    .foregroundStyle(.secondary)
            }
            ProgressRing(
                progress: totalCount == 0 ? 0 : Double(doneCount) / Double(totalCount),
                color: glowHex == nil ? .primary : glowColor,
                size: 52, lineWidth: 5
            )
            .accessibilityLabel("\(doneCount) of \(totalCount) done")
        }
    }

    private func workloadText(_ workload: Today.Workload) -> String {
        var parts = ["Planned \(durationText(workload.planned))"]
        if let free = workload.free {
            parts.append(free >= 0 ? "\(durationText(free)) free" : "\(durationText(-free)) over")
        }
        if workload.withoutEstimate > 0 {
            parts.append("\(workload.withoutEstimate) without estimate")
        }
        return parts.joined(separator: " · ")
    }

    // MARK: Filter

    private var filterPills: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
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
            ForEach(Array(overdue.enumerated()), id: \.offset) { index, item in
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
            ForEach(Array(schedule.enumerated()), id: \.offset) { index, entry in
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
            ForEach(Array(tomorrow.enumerated()), id: \.offset) { index, entry in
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
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    /// The first card a swipe can act on, in reading order, for the
    /// one-time peek. Events and work blocks do not swipe, so they are
    /// skipped; completed tasks are not peeked at.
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
        if case .occurrence(let row) = entry {
            return CalendarOccurrence(row).id
        }
        return nil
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
            content()
        }
    }

    @ViewBuilder
    private func completedDrawer(_ done: [TaskRow]) -> some View {
        Button {
            withAnimation(Motion.smooth(reduceMotion: reduceMotion)) {
                showsDone.toggle()
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.bold))
                    .rotationEffect(.degrees(showsDone ? 90 : 0))
                Text("COMPLETED (\(done.count))")
                    .font(.caption.monospaced().weight(.semibold))
                    .tracking(1.4)
                Spacer()
            }
            .foregroundStyle(.secondary)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(showsDone ? "Hide completed tasks" : "Show completed tasks")
        .padding(.top, 10)
        if showsDone {
            ForEach(done) { row in
                TaskCardView(row: row, swipeEnabled: true)
                    .opacity(0.65)
                    .transition(.opacity)
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "checkmark.circle")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text(selectedCategoryID == nil ? "Nothing for today" : "Nothing in this area today")
                .font(.headline)
            Text("Tap + to add a task.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if selectedCategoryID != nil {
                Button("Show all areas") {
                    withAnimation(Motion.snappy(reduceMotion: reduceMotion)) {
                        selectedCategoryID = nil
                    }
                }
                .buttonStyle(.bordered)
                .frame(minHeight: 44)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 44)
    }
}

