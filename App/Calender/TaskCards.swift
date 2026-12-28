import SwiftUI
import Domain
import Application

// MARK: - Task card

/// One task as a card: animated checkbox, title, the facts that matter
/// (deadline, planned day, next block, waiting-for, subtasks), its area and
/// project tags, and a visible focus button. Completing springs the tick
/// in and strikes the title through; the card then moves with the list.
struct TaskCardView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let row: TaskRow
    /// The booked time this card stands for, on a day that shows the
    /// task by its time. Rescheduling the card moves this time.
    var block: ScheduledWorkBlock?
    /// The day whose list shows the card, which then needs no date of its own.
    var listedOn: LocalDay?
    /// Hide the project tag where the project is already the context.
    var showsProject = true
    /// One line: title, time and a mark when it waits for another task.
    /// The rest is a tap away, in the editor.
    var compact = false
    /// The four automatic swipe actions, long-press menu and VoiceOver
    /// actions. In Today, and in Areas' grouped open tasks.
    var swipeEnabled = false
    /// This is the first swipeable card and Today is visible: play the
    /// one-time swipe peek.
    var peekActive = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.isRowInCard) private var isRowInCard
    @State private var showsReschedule = false
    @State private var showsRepetition = false
    @State private var showsEditor = false
    /// What the editor opens with, if it was opened for one thing.
    @State private var editorPicker: TaskEditorSheet.PickerKind?
    /// Chosen in the reschedule sheet, and used once it has closed, so
    /// that a question or a problem can appear.
    @State private var pickedDay: LocalDay?
    private let preferences = AppPreferences()

    private var task: TaskItem { row.task }
    private var category: Domain.Category? { model.category(task.categoryID) }
    private var accentHex: String? { category?.colorHex ?? model.project(task.projectID)?.colorHex }

    var body: some View {
        Group {
            if swipeEnabled {
                TodaySwipeCard(
                    title: task.title, plan: plan,
                    resolve: resolveSwipeAction, menuKinds: Self.menuKinds,
                    peekActive: peekActive,
                    extraMenuItems: editorMenuItems + repetitionMenuItems
                ) {
                    card
                }
            } else {
                card
                    .holdMenu(task.title, radius: isRowInCard ? 20 : Radius.card, bleed: isRowInCard ? 12 : 0) {
                        (editorMenuItems + repetitionMenuItems).map { HoldMenuItem($0.title, $0.symbol, action: $0.perform) }
                    }
            }
        }
        .sheet(isPresented: $showsReschedule, onDismiss: {
            guard let day = pickedDay else { return }
            pickedDay = nil
            Task { await model.reschedule(row, to: day, block: block) }
        }) {
            RescheduleSheet(title: task.title, initialDay: model.todayDay.adding(days: 1)) { pickedDay = $0 }
            .environment(\.isRowInCard, false)
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showsRepetition) {
            RepetitionEditorSheet(target: .task(task))
                .environment(\.isRowInCard, false)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showsEditor) {
            TaskEditorSheet(task: task, booking: booking, opening: editorPicker)
                .environment(\.isRowInCard, false)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
    }

    private var booking: ScheduledWorkBlock? { block ?? model.booking(of: row) }

    private var plan: SwipePlan {
        .task(task, booking: booking, isWaiting: !row.waitingFor.isEmpty, at: model.now)
    }

    private func edit(_ picker: TaskEditorSheet.PickerKind? = nil) {
        guard !HoldMenu.isOpen else { return }
        editorPicker = picker
        showsEditor = true
    }

    /// Tap opens the editor; long-press and VoiceOver carry Edit too.
    private var editorMenuItems: [SwipeExtraMenuItem] {
        [SwipeExtraMenuItem(title: "Edit…", symbol: "pencil") { edit() }]
    }

    /// Long-press (and VoiceOver) entry to the repetition editor.
    /// A completed task cannot start repeating — the core refuses —
    /// so it is not offered there.
    private var repetitionMenuItems: [SwipeExtraMenuItem] {
        guard !task.isCompleted else { return [] }
        return [SwipeExtraMenuItem(
            title: task.schedule == nil ? "Make Repeating…" : "Repetition…",
            symbol: "repeat"
        ) {
            showsRepetition = true
        }]
    }

    private static let menuKinds: [SwipeActionKind] = [
        .complete, .moveDay, .rescheduleTomorrow, .reschedulePicker, .focus, .file, .archive, .delete
    ]

    /// How a catalog action applies to this task, or nil when it does not:
    /// no rescheduling or focus once completed, no archive until completed,
    /// no skip (that is for occurrences), and a repeating task reschedules
    /// by occurrence, not by planned day.
    private func resolveSwipeAction(_ kind: SwipeActionKind) -> ResolvedSwipeAction? {
        func action(
            dedupeKey: String? = nil, title: String, shortTitle: String, accessibilityTitle: String,
            symbol: String? = nil, swipeSymbol: String? = nil,
            perform: @escaping () -> Void
        ) -> ResolvedSwipeAction {
            ResolvedSwipeAction(
                kind: kind, dedupeKey: dedupeKey ?? kind.rawValue, title: title, shortTitle: shortTitle,
                accessibilityTitle: accessibilityTitle, symbol: symbol ?? kind.symbol,
                swipeSymbol: swipeSymbol ?? kind.swipeSymbol,
                tint: kind.tint, isDestructive: kind.isDestructive, perform: perform
            )
        }
        switch kind {
        case .moveDay:
            guard !task.isCompleted, task.schedule == nil, let day = plan.day else { return nil }
            let words = SwipeDayWords(day, today: model.todayDay)
            return action(
                dedupeKey: words.dedupeKey, title: "Reschedule to \(words.name)", shortTitle: words.name,
                accessibilityTitle: "Reschedule \(task.title) to \(words.name)",
                symbol: words.symbol, swipeSymbol: words.symbol
            ) {
                Task { await model.reschedule(row, to: day, block: block) }
            }
        case .file:
            guard !task.isCompleted, task.projectID == nil, task.parentTaskID == nil else { return nil }
            return action(
                title: "Choose Project…", shortTitle: "Project",
                accessibilityTitle: "Choose a project for \(task.title)"
            ) {
                edit(.project)
            }
        case .edit:
            return action(title: "Edit…", shortTitle: "Edit", accessibilityTitle: "Edit \(task.title)") { edit() }
        case .complete:
            let title = task.isCompleted ? "Reopen" : "Complete"
            return action(
                title: title, shortTitle: title,
                accessibilityTitle: "\(title) \(task.title)",
                symbol: task.isCompleted ? "arrow.uturn.backward" : kind.symbol,
                swipeSymbol: task.isCompleted ? "arrow.uturn.backward" : kind.swipeSymbol
            ) {
                Task { await model.setCompleted(row, !task.isCompleted, undoable: true) }
            }
        case .rescheduleTomorrow:
            guard !task.isCompleted, task.schedule == nil,
                  !(booking.map(model.isTomorrow) ?? false) else { return nil }
            return action(
                title: "Reschedule to Tomorrow", shortTitle: "Tomorrow",
                accessibilityTitle: "Reschedule \(task.title) to tomorrow"
            ) {
                Task { await model.reschedule(row, to: model.todayDay.adding(days: 1), block: block) }
            }
        case .reschedulePicker:
            guard !task.isCompleted, task.schedule == nil else { return nil }
            return action(
                title: "Reschedule…", shortTitle: "Reschedule",
                accessibilityTitle: "Reschedule \(task.title) to a chosen day"
            ) {
                showsReschedule = true
            }
        case .focus:
            guard !task.isCompleted else { return nil }
            return action(
                title: "Focus", shortTitle: "Focus",
                accessibilityTitle: "Focus on \(task.title)"
            ) {
                let minutes = AppSettings.focusMinutes(estimate: task.estimatedDuration)
                Task { await model.startFocus(on: task.id, minutes: minutes) }
            }
        case .archive:
            guard task.isCompleted, !task.isArchived else { return nil }
            return action(
                title: "Archive", shortTitle: "Archive",
                accessibilityTitle: "Archive \(task.title)"
            ) {
                Task { await model.archive(row) }
            }
        case .delete:
            return action(
                title: "Delete", shortTitle: "Delete",
                accessibilityTitle: "Delete \(task.title) to Trash"
            ) {
                Task { await model.trash(row) }
            }
        case .automatic, .skipOccurrence, .none:
            return nil
        }
    }

    @ViewBuilder
    private var card: some View {
        if isRowInCard { glowRow } else if compact { compactCard } else { fullCard }
    }

    private var checkbox: some View {
        Button {
            guard !HoldMenu.isOpen else { return }
            Task { await model.setCompleted(row, !task.isCompleted) }
        } label: {
            AnimatedCheckbox(
                isDone: task.isCompleted,
                color: accentHex.map(Color.text(hex:)) ?? Color.ink
            )
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(task.isCompleted ? "Reopen \(task.title)" : "Complete \(task.title)")
        .appSensoryFeedback(.success, trigger: task.isCompleted)
    }

    // MARK: In a card of the Glow design

    private var glowRow: some View {
        GlowRow(title: task.title, detail: rowDetail, dot: rowDot, isDone: task.isCompleted) {
            checkbox
        } trailing: {
            rowEnd
        }
        .onTapGesture { edit() }
        .accessibilityAction(named: "Edit \(task.title)") { edit() }
    }

    /// Where it belongs, and what is special about it.
    private var rowDetail: String? {
        guard !compact, !task.isCompleted else { return nil }
        var parts = [category?.name, showsProject ? model.project(task.projectID)?.title : nil].compactMap { $0 }
        if row.subtaskCount > 0 { parts.append("\(row.completedSubtaskCount) of \(row.subtaskCount) subtasks") }
        if let waiting = row.waitingFor.first {
            parts.append("waiting for \(waiting.title)" + (row.waitingFor.count > 1 ? " and \(row.waitingFor.count - 1) more" : ""))
        }
        parts += task.tags.map { "+\($0)" }
        let text = parts.joined(separator: ", ")
        return text.isEmpty ? nil : text.prefix(1).uppercased() + text.dropFirst()
    }

    private var rowDot: Color? {
        let project = showsProject ? model.project(task.projectID) : nil
        return (category?.colorHex ?? project?.colorHex).map { Color.fill(hex: $0) }
    }

    @ViewBuilder
    private var rowEnd: some View {
        if !task.isCompleted {
            if compact, !row.waitingFor.isEmpty {
                Image(systemName: "link")
                    .font(TypeScale.icon(13))
                    .foregroundStyle(Color.secondaryText)
                    .accessibilityLabel("Waiting for \(row.waitingFor.map(\.title).formatted(.list(type: .and)))")
            }
            if task.priority == .high || task.priority == .urgent {
                Image(systemName: "exclamationmark")
                    .font(TypeScale.captionBold)
                    .foregroundStyle(task.priority == .urgent ? Color.overdue : Color.secondaryText)
                    .padding(.trailing, 4)
                    .accessibilityLabel("\(task.priority.label) priority")
            }
        }
        if let shortMeta {
            GlowRowNote(text: shortMeta, isDone: task.isCompleted, isLate: isOverdue)
                .accessibilityLabel(meta ?? shortMeta)
        } else if !compact, !task.isCompleted {
            focusButton
                .frame(width: 44, height: 44)
                .padding(.trailing, -10)
        }
    }

    private var focusButton: some View {
        Button {
            guard !HoldMenu.isOpen else { return }
            let minutes = AppSettings.focusMinutes(estimate: task.estimatedDuration)
            Task { await model.startFocus(on: task.id, minutes: minutes) }
        } label: {
            Image(systemName: Look.isGlow ? "clock" : "timer")
                .font(TypeScale.icon(20))
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.secondaryText)
        .accessibilityLabel("Focus on \(task.title)")
    }

    private var compactCard: some View {
        HStack(spacing: Spacing.xs) {
            checkbox
            Text(task.title)
                .font(TypeScale.bodyMedium)
                .strikethrough(task.isCompleted)
                .foregroundStyle(task.isCompleted ? Color.secondaryText : Color.ink)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 1)
                .animation(Motion.smooth(reduceMotion: reduceMotion), value: task.isCompleted)
            Spacer(minLength: Spacing.s)
            if !task.isCompleted {
                if !row.waitingFor.isEmpty {
                    Image(systemName: "link")
                        .font(TypeScale.icon(13))
                        .foregroundStyle(Color.secondaryText)
                        .accessibilityLabel(
                            "Waiting for \(row.waitingFor.map(\.title).formatted(.list(type: .and)))"
                        )
                }
                if task.priority == .high || task.priority == .urgent {
                    Image(systemName: "exclamationmark")
                        .font(TypeScale.captionBold)
                        .foregroundStyle(task.priority == .urgent ? Color.overdue : Color.secondaryText)
                        .accessibilityLabel("\(task.priority.label) priority")
                }
                if let shortMeta {
                    Text(shortMeta)
                        .font(TypeScale.caption)
                        .foregroundStyle(isOverdue ? Color.overdue : Color.secondaryText)
                        .monospacedDigit()
                        .lineLimit(1)
                        .fixedSize()
                        .accessibilityLabel(meta ?? shortMeta)
                }
            }
        }
        .padding(.leading, preferences.cardDensity.cardHorizontalPadding)
        .padding(.trailing, Spacing.l)
        .cardSurface()
        .contentShape(Rectangle())
        .onTapGesture { edit() }
        .accessibilityAction(named: "Edit \(task.title)") { edit() }
    }

    /// The one date that matters most: overdue, then the booked time,
    /// the deadline, the planned day.
    private var shortMeta: String? {
        func day(_ day: LocalDay) -> String {
            day == model.todayDay
                ? "Today"
                : day.start(in: .current).formatted(.dateTime.day().month(.abbreviated))
        }
        if isOverdue, let deadline = task.deadline { return "Due \(day(deadline.day))" }
        if let block {
            return block.isAllDaySpan
                ? "All day" : block.startDate.formatted(date: .omitted, time: .shortened)
        }
        if let block = row.nextBlock {
            let date = LocalDay(containing: block.startDate, in: .current)
            return date == model.todayDay
                ? block.startDate.formatted(date: .omitted, time: .shortened) : day(date)
        }
        if let deadline = task.deadline {
            return deadline.day == listedOn ? "Due" : "Due \(day(deadline.day))"
        }
        // In a card, today needs no words.
        let known = listedOn ?? (isRowInCard ? model.todayDay : nil)
        return task.plannedDay == known ? nil : task.plannedDay.map(day)
    }

    private var fullCard: some View {
        HStack(alignment: .top, spacing: Spacing.xs) {
            checkbox

            // Typography: title is body text (never Didot — that is
            // for display sizes like the project chapter title);
            // meta sits tight under it with tabular figures so
            // dates/times/counts don't jitter; area + project form
            // one quiet context line below.
            VStack(alignment: .leading, spacing: 3) {
                Text(task.title)
                    .font(TypeScale.bodyMedium)
                    .lineSpacing(1)
                    .strikethrough(task.isCompleted)
                    .foregroundStyle(task.isCompleted ? Color.secondaryText : Color.ink)
                    .animation(Motion.smooth(reduceMotion: reduceMotion), value: task.isCompleted)
                if let meta {
                    Text(meta)
                        .font(TypeScale.caption)
                        .foregroundStyle(isOverdue ? AnyShapeStyle(Color.overdue) : AnyShapeStyle(Color.secondaryText))
                        .monospacedDigit()
                        .lineLimit(2)
                }
                contextLine
                if !tags.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(tags, id: \.text) { tag in
                            TagPill(text: tag.text, systemImage: tag.symbol, color: tag.color)
                        }
                    }
                    .padding(.top, 3)
                }
            }
            .padding(.vertical, preferences.cardDensity.cardVerticalPadding)

            Spacer(minLength: 0)

            if !task.isCompleted {
                focusButton
            }
        }
        .padding(.horizontal, preferences.cardDensity.cardHorizontalPadding)
        .cardSurface()
        .contentShape(Rectangle())
        .onTapGesture { edit() }
        .accessibilityAction(named: "Edit \(task.title)") { edit() }
    }

    private var isOverdue: Bool {
        task.deadline.map { !task.isCompleted && $0.isOverdue(asOf: Date(), in: .current) } ?? false
    }

    private var meta: String? {
        var parts: [String] = []
        if let deadline = task.deadline {
            parts.append((isOverdue ? "Overdue: " : "Due ") + deadline.text)
        }
        if let planned = task.plannedDay, planned != model.todayDay {
            parts.append("Planned \(planned.shortText)")
        }
        if let block {
            parts.append(block.detailText)
        } else if let block = row.nextBlock {
            parts.append(block.startDate.rangeText(to: block.endDate))
        }
        if let estimate = task.estimatedDuration {
            parts.append(durationText(estimate))
        }
        if row.subtaskCount > 0 {
            parts.append("\(row.completedSubtaskCount)/\(row.subtaskCount) subtasks")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private struct Tag {
        let text: String
        let symbol: String?
        let color: Color
    }

    /// Area dot + area name, then the project: one context line with
    /// a clear hierarchy (area leads in its color, project follows
    /// quieter) instead of two equal pills. The dot is decorative;
    /// both names stay as text for VoiceOver.
    @ViewBuilder
    private var contextLine: some View {
        let project = showsProject ? model.project(task.projectID) : nil
        if category != nil || project != nil {
            HStack(spacing: 6) {
                Circle()
                    .fill(
                        category.map { Color.fill(hex: $0.colorHex) }
                            ?? project.map { Color.fill(hex: $0.colorHex) }
                            ?? Color.secondaryText
                    )
                    .frame(width: 7, height: 7)
                    .accessibilityHidden(true)
                if let category {
                    Text(category.name)
                        .font(TypeScale.captionSemibold)
                        .foregroundStyle(Color.text(hex: category.colorHex))
                        .lineLimit(1)
                        .layoutPriority(1)
                }
                if category != nil, project != nil {
                    Text("›")
                        .font(TypeScale.caption.weight(.light))
                        .foregroundStyle(Color.secondaryText)
                        .accessibilityHidden(true)
                }
                if let project {
                    HStack(spacing: 3) {
                        Image(systemName: "folder")
                            .font(TypeScale.micro.weight(.light))
                            .accessibilityHidden(true)
                        Text(project.title)
                            .font(TypeScale.caption)
                            .lineLimit(1)
                    }
                    .foregroundStyle(Color.secondaryText)
                }
            }
            .padding(.top, 3)
        }
    }

    /// Pills are now only for state that needs flagging (priority,
    /// waiting-for); area/project live in `contextLine` above.
    private var tags: [Tag] {
        var tags: [Tag] = []
        if task.priority == .high || task.priority == .urgent {
            tags.append(Tag(
                text: task.priority.label, symbol: "exclamationmark",
                color: task.priority == .urgent ? Color.overdue : Color.secondaryText
            ))
        }
        if let waiting = row.waitingFor.first {
            let extra = row.waitingFor.count > 1 ? " +\(row.waitingFor.count - 1)" : ""
            tags.append(Tag(text: "Waiting for \(waiting.title)\(extra)", symbol: "hourglass", color: Color.secondaryText))
        }
        for tag in task.tags {
            tags.append(Tag(text: "+\(tag)", symbol: Glyph.tag, color: Color.secondaryText))
        }
        return tags
    }
}

// MARK: - Occurrence card

/// One occurrence of a routine or repeating task, with its streak and a
/// visible way into the recurrence sheet (complete / skip / move this one /
/// move all future).
struct OccurrenceCardView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let occurrence: CalendarOccurrence
    /// The four automatic swipe actions, long-press menu and VoiceOver
    /// actions. Only in Today.
    var swipeEnabled = false
    /// This is the first swipeable card and Today is visible: play the
    /// one-time swipe peek.
    var peekActive = false
    /// The day whose list shows it, which then needs no date of its own.
    var listedOn: LocalDay?
    /// Only title and time, in a card of the Glow design.
    var compact = false
    @Environment(\.isRowInCard) private var isRowInCard
    private let preferences = AppPreferences()
    @State private var showsRecurrence = false
    @State private var showsReschedule = false
    /// Chosen in the reschedule sheet, and used once it has closed, so
    /// that a question or a problem can appear.
    @State private var pickedDay: LocalDay?

    private var streak: Int {
        occurrence.owner.kind == .routine ? model.routineStreaks[occurrence.owner.id] ?? 0 : 0
    }

    var body: some View {
        Group {
            if swipeEnabled {
                TodaySwipeCard(
                    title: occurrence.title, plan: plan,
                    resolve: resolveSwipeAction, menuKinds: Self.menuKinds,
                    peekActive: peekActive,
                    extraMenuItems: [SwipeExtraMenuItem(
                        title: "Repetition Options…", symbol: "repeat"
                    ) {
                        showsRecurrence = true
                    }]
                ) {
                    card
                }
            } else {
                card
            }
        }
        .sheet(isPresented: $showsReschedule, onDismiss: {
            guard let day = pickedDay else { return }
            pickedDay = nil
            Task { model.report(await model.moveOccurrence(occurrence, to: day)) }
        }) {
            RescheduleSheet(
                title: occurrence.title, initialDay: model.todayDay.adding(days: 1)
            ) { pickedDay = $0 }
            .environment(\.isRowInCard, false)
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
    }

    private var plan: SwipePlan {
        .occurrence(
            on: occurrence.effectiveDate, isCompleted: occurrence.isCompleted, isPaused: occurrence.isPaused,
            isTask: occurrence.owner.kind == .task, at: model.now
        )
    }

    private static let menuKinds: [SwipeActionKind] = [
        .complete, .moveDay, .rescheduleTomorrow, .reschedulePicker, .focus, .skipOccurrence, .delete
    ]

    /// How a catalog action applies to this occurrence. Rescheduling moves
    /// only this occurrence; deleting one is skipping it, and is labelled
    /// that way — the series is never deleted from a swipe. Archive does
    /// not apply, and focus needs a task to focus on.
    private func resolveSwipeAction(_ kind: SwipeActionKind) -> ResolvedSwipeAction? {
        func action(
            dedupeKey: String? = nil, title: String, shortTitle: String,
            accessibilityTitle: String, symbol: String? = nil,
            swipeSymbol: String? = nil, tint: Color? = nil,
            perform: @escaping () -> Void
        ) -> ResolvedSwipeAction {
            ResolvedSwipeAction(
                kind: kind, dedupeKey: dedupeKey ?? kind.rawValue, title: title,
                shortTitle: shortTitle, accessibilityTitle: accessibilityTitle,
                symbol: symbol ?? kind.symbol,
                swipeSymbol: swipeSymbol ?? kind.swipeSymbol,
                tint: tint ?? kind.tint,
                isDestructive: false, perform: perform
            )
        }
        switch kind {
        case .moveDay:
            guard let day = plan.day else { return nil }
            let words = SwipeDayWords(day, today: model.todayDay)
            return action(
                dedupeKey: words.dedupeKey, title: "Reschedule to \(words.name)", shortTitle: words.name,
                accessibilityTitle: "Move \(occurrence.title) to \(words.name)",
                symbol: words.symbol, swipeSymbol: words.symbol
            ) {
                Task { model.report(await model.moveOccurrence(occurrence, to: day)) }
            }
        case .edit:
            return action(
                title: "Repetition Options…", shortTitle: "Options",
                accessibilityTitle: "Repetition options for \(occurrence.title)"
            ) {
                showsRecurrence = true
            }
        case .complete:
            let title = occurrence.isCompleted ? "Reopen" : "Complete"
            return action(
                title: title, shortTitle: title,
                accessibilityTitle: "\(title) \(occurrence.title)",
                symbol: occurrence.isCompleted ? "arrow.uturn.backward" : kind.symbol,
                swipeSymbol: occurrence.isCompleted ? "arrow.uturn.backward" : kind.swipeSymbol
            ) {
                Task {
                    let verb: PlanningActions.OccurrenceAction = occurrence.isCompleted ? .undo : .complete
                    let message = occurrence.isCompleted
                        ? "Reopened “\(occurrence.title)”"
                        : "Completed “\(occurrence.title)”"
                    model.report(await model.occurrence(verb, of: occurrence, undoMessage: message))
                }
            }
        case .rescheduleTomorrow:
            guard !occurrence.isCompleted, !occurrence.isPaused, !model.isTomorrow(occurrence) else { return nil }
            return action(
                title: "Reschedule to Tomorrow", shortTitle: "Tomorrow",
                accessibilityTitle: "Move \(occurrence.title) to tomorrow"
            ) {
                Task {
                    let message = "“\(occurrence.title)” moved to tomorrow"
                    model.report(await model.moveOccurrenceToTomorrow(occurrence, undoMessage: message))
                }
            }
        case .reschedulePicker:
            guard !occurrence.isCompleted, !occurrence.isPaused else { return nil }
            return action(
                title: "Reschedule…", shortTitle: "Reschedule",
                accessibilityTitle: "Move \(occurrence.title) to a chosen day"
            ) {
                showsReschedule = true
            }
        case .focus:
            guard occurrence.owner.kind == .task, !occurrence.isCompleted else { return nil }
            return action(
                title: "Focus", shortTitle: "Focus",
                accessibilityTitle: "Focus on \(occurrence.title)"
            ) {
                let minutes = AppSettings.focusMinutes(estimate: occurrence.estimatedDuration)
                Task { await model.startFocus(on: occurrence.owner.id, minutes: minutes) }
            }
        case .skipOccurrence, .delete:
            guard !occurrence.isCompleted, !occurrence.isPaused else { return nil }
            return action(
                dedupeKey: "skipOccurrence",
                title: "Skip Occurrence", shortTitle: "Skip",
                accessibilityTitle: "Skip \(occurrence.title)",
                symbol: SwipeActionKind.skipOccurrence.symbol,
                swipeSymbol: SwipeActionKind.skipOccurrence.swipeSymbol,
                tint: SwipeActionKind.skipOccurrence.tint
            ) {
                Task {
                    let message = "Skipped “\(occurrence.title)”"
                    model.report(await model.occurrence(.skip, of: occurrence, undoMessage: message))
                }
            }
        case .automatic, .archive, .file, .none:
            return nil
        }
    }

    private var card: some View {
        Group {
            if isRowInCard { glowRow } else { paperCard }
        }
        .sheet(isPresented: $showsRecurrence) {
            RecurrenceSheet(occurrence: occurrence)
                .environment(\.isRowInCard, false)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
    }

    private var checkbox: some View {
        Button {
            Task {
                let action: PlanningActions.OccurrenceAction = occurrence.isCompleted ? .undo : .complete
                model.report(await model.occurrence(action, of: occurrence))
            }
        } label: {
            AnimatedCheckbox(isDone: occurrence.isCompleted, color: Color.ink)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            occurrence.isCompleted ? "Reopen \(occurrence.title)" : "Complete \(occurrence.title)"
        )
        .appSensoryFeedback(.success, trigger: occurrence.isCompleted)
    }

    /// A tap opens what the "…" of the Paper card does.
    private var glowRow: some View {
        GlowRow(title: occurrence.title, detail: rowDetail, isDone: occurrence.isCompleted) {
            checkbox
        } trailing: {
            GlowRowNote(text: rowTime, isDone: occurrence.isCompleted)
        }
        .onTapGesture { if !HoldMenu.isOpen { showsRecurrence = true } }
        .accessibilityAction(named: "Repetition options for \(occurrence.title)") { showsRecurrence = true }
    }

    private var rowDetail: String? {
        var parts: [String] = []
        if !compact { parts.append("Repeats") }
        if !compact, streak > 0 { parts.append("\(streak) streak") }
        if occurrence.isRescheduled { parts.append(parts.isEmpty ? "Moved" : "moved") }
        if occurrence.isPaused { parts.append(parts.isEmpty ? "Paused" : "paused") }
        return parts.isEmpty || occurrence.isCompleted ? nil : parts.joined(separator: ", ")
    }

    private var rowTime: String {
        let day = LocalDay(containing: occurrence.effectiveDate, in: .current)
        let today = model.todayDay
        let isKnown = day == listedOn || day == today || day == today.adding(days: 1)
        return isKnown ? occurrence.effectiveDate.timeText : day.shortText
    }

    private var paperCard: some View {
        HStack(alignment: .top, spacing: Spacing.xs) {
            checkbox

            VStack(alignment: .leading, spacing: 3) {
                Text(occurrence.title)
                    .font(TypeScale.bodyMedium)
                    .lineSpacing(1)
                    .strikethrough(occurrence.isCompleted)
                    .foregroundStyle(occurrence.isCompleted ? Color.secondaryText : Color.ink)
                    .animation(Motion.smooth(reduceMotion: reduceMotion), value: occurrence.isCompleted)
                Text(timeText)
                    .font(TypeScale.caption)
                    .foregroundStyle(Color.secondaryText)
                    .monospacedDigit()
                    .lineLimit(2)
                HStack(spacing: 6) {
                    TagPill(text: "Repeats", systemImage: "repeat")
                    if streak > 0 {
                        TagPill(text: "\(streak) streak", systemImage: "flame.fill", color: Color.amber)
                    }
                    if occurrence.isRescheduled {
                        TagPill(text: "Moved", systemImage: "arrow.turn.down.right")
                    }
                    if occurrence.isPaused {
                        TagPill(text: "Paused", systemImage: "pause.circle")
                    }
                }
                .padding(.top, 3)
            }
            .padding(.vertical, preferences.cardDensity.cardVerticalPadding)

            Spacer(minLength: 0)

            Button {
                showsRecurrence = true
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(TypeScale.icon(20))
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.secondaryText)
            .accessibilityLabel("Repetition options for \(occurrence.title)")
        }
        .padding(.horizontal, preferences.cardDensity.cardHorizontalPadding)
        .cardSurface()
        .contentShape(Rectangle())
        .onTapGesture { if !HoldMenu.isOpen { showsRecurrence = true } }
    }

    private var timeText: String {
        let day = LocalDay(containing: occurrence.effectiveDate, in: .current)
        let time = occurrence.effectiveDate.timeText
        var text = day == model.todayDay ? time : "\(day.shortText), \(time)"
        if let estimate = occurrence.estimatedDuration {
            text += " · \(durationText(estimate))"
        }
        return text
    }
}

// MARK: - Schedule entry card

/// An event, a work block or an occurrence, by time.
struct EntryCardView: View {
    @Environment(AppModel.self) private var model
    let entry: Today.Entry
    var swipeEnabled = false
    var peekActive = false
    @Environment(\.isRowInCard) private var isRowInCard

    var body: some View {
        switch entry {
        case .occurrence(let row):
            OccurrenceCardView(occurrence: CalendarOccurrence(row), swipeEnabled: swipeEnabled, peekActive: peekActive)
        case .event(let event):
            plainCard(
                title: event.title,
                time: eventTime(event),
                symbol: "calendar",
                isDone: false
            )
        case .block(let block, let isDone):
            // The booked time of a task is that task, with everything a task
            // can do. A repeating one is completed by its occurrence.
            if let row = model.taskRow(block.taskID), row.task.schedule == nil {
                TaskCardView(row: row, block: block, swipeEnabled: swipeEnabled, peekActive: peekActive)
            } else if block.taskID == nil {
                EventBlockCard(block: block)
            } else {
                plainCard(
                    title: block.title,
                    time: block.startDate.rangeText(to: block.endDate),
                    symbol: "clock",
                    isDone: isDone
                )
            }
        }
    }

    private func eventTime(_ event: CalendarEventSnapshot) -> String {
        if case .timed(let start, let end) = event.timing {
            return start.rangeText(to: end)
        }
        return "All day"
    }

    private func plainCard(title: String, time: String, symbol: String, isDone: Bool) -> some View {
        HStack(spacing: Spacing.m) {
            Image(systemName: symbol)
                .font(TypeScale.icon(20))
                .foregroundStyle(Color.secondaryText)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(TypeScale.bodyMedium)
                    .lineSpacing(1)
                    .strikethrough(isDone)
                    .foregroundStyle(isDone ? Color.secondaryText : Color.ink)
                Text(time)
                    .font(TypeScale.caption)
                    .foregroundStyle(Color.secondaryText)
                    .monospacedDigit()
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, isRowInCard ? 0 : Spacing.l)
        .padding(.vertical, Spacing.m)
        .cardSurface()
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Recurrence sheet

/// "Only this occurrence" or "all future", wired to the real actions.
/// The result — success or the exact reason a change was refused — is
/// shown inline, like the mockup's validation panel.
struct RecurrenceSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let occurrence: CalendarOccurrence
    @State private var message: String?
    @State private var isError = false
    @State private var isWorking = false
    @State private var showsEditor = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.l) {
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        Text(occurrence.title)
                            .font(TypeScale.title)
                            .tracking(-0.3)
                            .foregroundStyle(Color.ink)
                        Text("\(occurrence.effectiveDate.formatted(date: .abbreviated, time: .shortened)) · repeats")
                            .font(TypeScale.subhead)
                            .foregroundStyle(Color.secondaryText)
                            .monospacedDigit()
                    }

                    if let message {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                                .foregroundStyle(isError ? Color.overdue : Color.ink)
                            Text(message).font(TypeScale.subhead).foregroundStyle(Color.ink)
                            Spacer(minLength: 0)
                        }
                        .padding(14)
                        .background(Color.card, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                                .strokeBorder(isError ? Color.overdue.opacity(0.5) : Color.hairline, lineWidth: 1)
                        }
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
                    }

                    SectionHeader(title: "Only this occurrence")
                    options(spacing: 10) {
                        if occurrence.isCompleted {
                            option(
                                "Undo completion", symbol: "arrow.uturn.backward",
                                detail: "This occurrence becomes open again."
                            ) {
                                await run(success: "Completion undone for this occurrence.") { await model.occurrence(.undo, of: occurrence) }
                            }
                        } else {
                            option(
                                "Complete this occurrence", symbol: "checkmark.circle",
                                detail: "Later occurrences are unchanged."
                            ) {
                                await run(success: "Done for this occurrence. The series continues.") { await model.occurrence(.complete, of: occurrence) }
                            }
                            option(
                                "Skip this occurrence", symbol: "forward.end",
                                detail: "Neither adds to a streak nor breaks it."
                            ) {
                                await run(success: "Skipped. The series continues.") { await model.occurrence(.skip, of: occurrence) }
                            }
                            if !model.isTomorrow(occurrence) {
                                option(
                                    "Move to tomorrow", symbol: "calendar.badge.plus",
                                    detail: "Only this occurrence moves, keeping its time."
                                ) {
                                    await run(success: "Moved to tomorrow. Later occurrences are unchanged.") { await model.moveOccurrenceToTomorrow(occurrence) }
                                }
                            }
                        }
                    }

                    SectionHeader(title: "All future occurrences")
                    options(spacing: Spacing.l) {
                    option(
                        "Edit repetition…", symbol: "repeat",
                        detail: "Change how often it repeats, which days, and when it ends. Earlier days keep the schedule they had."
                    ) {
                        showsEditor = true
                    }
                    option(
                        "Shift the series one day later", symbol: "calendar.badge.clock",
                        detail: occurrence.originalDay < model.todayDay
                            ? "The next occurrence and every later one move one day later. This one and the past stay as they are."
                            : "This and every later occurrence move one day later. The past keeps the schedule it had."
                    ) {
                        await run(success: "The series now runs one day later.") { await model.moveFutureOccurrencesOneDayLater(occurrence) }
                    }
                    }
                }
                .padding(Spacing.screenInset)
                .animation(Motion.smooth(reduceMotion: reduceMotion), value: message)
            }
            .background(PageBackground())
            .navigationTitle("Repetition")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .feedbackHost()
        .sheet(isPresented: $showsEditor) {
            if let target = editorTarget {
                RepetitionEditorSheet(target: target)
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
            }
        }
    }

    /// The editor for this occurrence's routine or repeating task.
    private var editorTarget: RepetitionEditorSheet.Target? {
        switch occurrence.owner.kind {
        case .routine:
            return model.routines.first { $0.id == occurrence.owner.id }
                .map { .routine($0) }
        case .task:
            return model.taskRow(occurrence.owner.id).map { .task($0.task) }
        default:
            return nil
        }
    }

    @ViewBuilder
    private func options<Options: View>(spacing: CGFloat, @ViewBuilder _ options: () -> Options) -> some View {
        if Look.isGlow {
            GlowGroup(content: options)
        } else {
            VStack(spacing: spacing, content: options)
        }
    }

    private func option(
        _ title: String, symbol: String, detail: String,
        action: @escaping () async -> Void
    ) -> some View {
        Button {
            Task { await action() }
        } label: {
            HStack(spacing: Spacing.m) {
                Image(systemName: symbol)
                    .font(TypeScale.icon(20))
                    .foregroundStyle(Color.ink)
                    .frame(width: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(TypeScale.bodyMedium).foregroundStyle(Color.ink)
                    Text(detail).font(TypeScale.subhead).foregroundStyle(Color.secondaryText)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                if isWorking {
                    ProgressView()
                }
            }
            .padding(.vertical, 14)
            .padding(.horizontal, Look.isGlow ? 0 : 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isWorking)
        .cardSurface()
    }

    private func run(
        success: String, _ work: () async -> AppModel.OccurrenceOutcome
    ) async {
        guard !isWorking else { return }
        isWorking = true
        let outcome = await work()
        isWorking = false
        withAnimation(Motion.smooth(reduceMotion: reduceMotion)) {
            switch outcome {
            case .done: (message, isError) = (success, false)
            case .cancelled: message = nil
            case .failed(let problem): (message, isError) = (problem, true)
            }
        }
    }
}

// MARK: - Reschedule sheet

/// Pick a new day for a task (its planned day) or for one occurrence
/// (only that occurrence moves, keeping its time). Tomorrow and a week
/// ahead are one tap; the calendar covers everything else.
struct RescheduleSheet: View {
    let title: String
    let initialDay: LocalDay
    let onPick: (LocalDay) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var date: Date

    init(title: String, initialDay: LocalDay, onPick: @escaping (LocalDay) -> Void) {
        self.title = title
        self.initialDay = initialDay
        self.onPick = onPick
        _date = State(initialValue: initialDay.start(in: .current))
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: Spacing.l) {
                Text(title)
                    .font(TypeScale.title)
                    .tracking(-0.3)
                    .foregroundStyle(Color.ink)
                HStack(spacing: Spacing.s) {
                    quickButton("Tomorrow", daysFromToday: 1)
                    quickButton("In a week", daysFromToday: 7)
                    Spacer(minLength: 0)
                }
                DatePicker(
                    "New day", selection: $date,
                    in: Calendar.current.startOfDay(for: Date())...,
                    displayedComponents: .date
                )
                .datePickerStyle(.graphical)
                .labelsHidden()
                Spacer(minLength: 0)
            }
            .padding(Spacing.screenInset)
            .background(PageBackground())
            .navigationTitle("Reschedule")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Reschedule") {
                        onPick(LocalDay(containing: date, in: .current))
                        dismiss()
                    }
                }
            }
        }
    }

    private func quickButton(_ label: String, daysFromToday: Int) -> some View {
        Button(label) {
            let day = LocalDay(containing: Date(), in: .current).adding(days: daysFromToday)
            date = day.start(in: .current)
        }
        .buttonStyle(.bordered)
        .frame(minHeight: 44)
    }
}
