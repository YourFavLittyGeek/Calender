import SwiftUI
import Domain
import Application

// MARK: - Task editor
//
// Compact ledger, one screen, no scrolling: title, seven field rows,
// notes, subtasks. Rows swipe to cycle/step their value and commit
// automatically on release (AutomaticSwipeRow — soft tint, one light
// outline icon, nothing revealed to press). Tapping a row opens its
// picker; long-press and VoiceOver carry the same actions. Subtasks
// swipe right to complete/reopen, left to delete to Trash; tapping
// one toggles it. Save is the only button that matters.

struct TaskEditorSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    let task: TaskItem
    /// The booked time that is shown and changed here.
    let booking: ScheduledWorkBlock?
    /// Opens with this choice.
    let opening: PickerKind?

    @State private var title: String
    @State private var notes: String
    @State private var categoryID: UUID?
    @State private var projectID: UUID?
    @State private var plannedDay: LocalDay?
    /// Minutes after midnight.
    @State private var time: Int?
    @State private var deadline: Deadline?
    @State private var estimate: TimeInterval?
    @State private var priority: Priority
    /// Tags as typed, `+errands +home`. Parsed on save; see `parsedTags`.
    @State private var tagsText: String
    @State private var picker: PickerKind?
    @State private var hasOpened = false
    @State private var showsRepetition = false
    @State private var newSubtask = ""
    @State private var problem: String?
    @State private var saving = false
    @State private var confirmsDiscard = false

    enum PickerKind: String, Identifiable {
        case area, project, planned, time, deadline, estimate, priority
        var id: Self { self }
    }

    init(task: TaskItem, booking: ScheduledWorkBlock?, opening: PickerKind? = nil) {
        self.task = task
        // A repeating task has its times from its repetition.
        self.booking = task.schedule == nil ? booking : nil
        self.opening = opening
        _title = State(initialValue: task.title)
        _notes = State(initialValue: task.notes)
        _categoryID = State(initialValue: task.categoryID)
        _projectID = State(initialValue: task.projectID)
        _plannedDay = State(initialValue: Self.day(of: task, self.booking))
        _time = State(initialValue: Self.time(of: self.booking))
        _deadline = State(initialValue: task.deadline)
        _estimate = State(initialValue: task.estimatedDuration)
        _priority = State(initialValue: task.priority)
        _tagsText = State(initialValue: task.tags.map { "+\($0)" }.joined(separator: " "))
    }

    /// The day of the booked time counts: that is where the other screens show it.
    private static func day(of task: TaskItem, _ booking: ScheduledWorkBlock?) -> LocalDay? {
        booking.map { LocalDay(containing: $0.startDate, in: .current) } ?? task.plannedDay
    }

    private static func time(of booking: ScheduledWorkBlock?) -> Int? {
        guard let booking, !booking.isAllDaySpan else { return nil }
        let start = LocalDateTime(booking.startDate, in: .current)
        return start.hour * 60 + start.minute
    }

    private var hasMoved: Bool {
        plannedDay != Self.day(of: task, booking) || time != Self.time(of: booking)
    }

    /// When it starts, if it has a time.
    private var start: Date? {
        guard let plannedDay, let time else { return nil }
        return try? LocalDateTime(day: plannedDay, hour: time / 60, minute: time % 60).date(in: .current)
    }

    private var length: TimeInterval {
        if estimate != task.estimatedDuration, let estimate { return estimate }
        return booking?.duration ?? estimate ?? defaultLength
    }

    private var defaultLength: TimeInterval {
        let minutes = AppSettings.defaultDurationMinutes
        return TimeInterval((minutes > 0 ? minutes : 30) * 60)
    }

    /// Where saving puts the task. Nil if neither its day, its time nor its length has changed.
    private var placement: TaskPlacement? {
        guard task.schedule == nil else { return nil }
        guard hasMoved || (start != nil && estimate != task.estimatedDuration && estimate != nil) else { return nil }
        guard let plannedDay else { return .nowhere }
        if let start { return .time(start, length: length) }
        // All day stays all day.
        return booking?.isAllDaySpan == true ? .day(plannedDay) : .dayOnly(plannedDay)
    }

    /// After its deadline, or at the time of something else.
    private var conflict: String? {
        guard let plannedDay, !task.isCompleted, hasMoved || deadline != task.deadline else { return nil }
        return model.conflict(start: start, day: plannedDay, length: length, deadline: deadline, besides: booking?.id)
    }

    /// The tags in the field, canonical, or nil if one cannot be a tag.
    /// Commas and spaces both separate; the `+` is optional here because
    /// the field itself says these are tags.
    private var parsedTags: [String]? {
        let words = tagsText.split(whereSeparator: { $0.isWhitespace || $0 == "," }).map(String.init)
        return try? TaskItem.normalizedTags(words)
    }

    /// The live task, for repetition state and subtasks.
    private var live: TaskItem {
        model.taskRow(task.id)?.task ?? task
    }

    /// Whether closing now would lose something. Subtasks already in
    /// the list are saved as they change.
    private var hasUnsavedChanges: Bool {
        title != task.title || notes != task.notes
            || categoryID != task.categoryID || projectID != task.projectID
            || hasMoved || deadline != task.deadline
            || estimate != task.estimatedDuration || priority != task.priority
            || parsedTags != task.tags
            || !newSubtask.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            Group {
                if Look.isGlow { glowContent } else { ledger }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(PageBackground())
            .navigationTitle("Edit Task")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        if hasUnsavedChanges { confirmsDiscard = true } else { dismiss() }
                    }
                    .disabled(saving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .fontWeight(.semibold)
                        .disabled(saving)
                        .accessibilityIdentifier("editor-save")
                }
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .task {
            guard let opening, !hasOpened else { return }
            hasOpened = true
            picker = opening
        }
        .sheet(item: $picker) { kind in
            pickerSheet(kind)
                .presentationDetents([.medium])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showsRepetition) {
            RepetitionEditorSheet(target: .task(live))
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
        .confirmationDialog(
            "Discard your changes?", isPresented: $confirmsDiscard,
            titleVisibility: .visible
        ) {
            Button("Discard Changes", role: .destructive) { dismiss() }
            Button("Keep Editing", role: .cancel) {}
        } message: {
            Text("Subtasks you added, completed or deleted here are already saved.")
        }
        // Swiping the sheet down would lose changes without asking.
        .interactiveDismissDisabled(hasUnsavedChanges || saving)
        .feedbackHost()
    }

    // MARK: The page

    private var ledger: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Title", text: $title)
                .font(TypeScale.title)
                .foregroundStyle(Color.ink)
                .lineLimit(1)
                .accessibilityIdentifier("editor-title")

            fieldRows
            notesField

            subtaskSection

            if let problem {
                Text(problem)
                    .font(TypeScale.caption)
                    .foregroundStyle(Color.overdue)
                    .lineLimit(2)
            }
            Text("Swipe a row to change it · tap for the picker")
                .font(TypeScale.caption)
                .foregroundStyle(Color.secondaryText)
                .frame(maxWidth: .infinity)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, Spacing.screenInset)
        .padding(.vertical, Spacing.m)
    }

    /// The same in the Glow design: one card of rows, and it scrolls.
    private var glowContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                TextField("Title", text: $title)
                    .font(TypeScale.display(38))
                    .tracking(-1.4)
                    .foregroundStyle(Color.ink)
                    .lineLimit(1)
                    .padding(.horizontal, 6)
                    .accessibilityIdentifier("editor-title")
                GlowGroup { fieldRows }
                notesField
                glowSubtasks
                if let problem {
                    Text(problem)
                        .font(TypeScale.caption)
                        .foregroundStyle(Color.overdue)
                        .padding(.horizontal, 6)
                }
                Text("Swipe a row to change it, or tap it to choose")
                    .font(TypeScale.caption)
                    .foregroundStyle(Color.secondaryText)
                    .frame(maxWidth: .infinity)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, Spacing.screenInset)
            .padding(.top, Spacing.s)
            .padding(.bottom, 40)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
    }

    private var glowSubtasks: some View {
        let rows = model.subtasks(of: task.id)
        let done = rows.count { $0.task.isCompleted }
        return VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Subtasks", detail: rows.isEmpty ? nil : "\(done) of \(rows.count)")
            GlowGroup {
                ForEach(rows) { subtaskRow($0) }
                HStack(spacing: Spacing.s) {
                    TextField("Add subtask", text: $newSubtask)
                        .font(TypeScale.body)
                        .foregroundStyle(Color.ink)
                        .submitLabel(.done)
                        .onSubmit { addSubtask() }
                        .accessibilityIdentifier("editor-add-subtask")
                    Button { addSubtask() } label: {
                        GlowIcon(.plus, size: 21)
                            .foregroundStyle(GlowColor.link)
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(GlowFlatButtonStyle(radius: 15))
                    .accessibilityLabel("Add subtask")
                }
                .frame(minHeight: 54)
            }
        }
    }

    @ViewBuilder
    private var fieldRows: some View {
        ledgerRow(
            icon: Glyph.area, label: "Area",
            value: model.category(categoryID)?.name ?? "None",
            identifier: "editor-area",
            next: { cycleArea(1) }, previous: { cycleArea(-1) }
        ) { picker = .area }
        ledgerRow(
            icon: Glyph.project, label: "Project",
            value: model.project(projectID)?.title ?? "None",
            identifier: "editor-project",
            next: { cycleProject(1) }, previous: { cycleProject(-1) }
        ) { if canChangeProject() { picker = .project } }
        ledgerRow(
            icon: "calendar", label: "Planned",
            value: plannedDay?.shortText ?? "None",
            identifier: "editor-planned",
            next: { stepPlanned(1) }, previous: { stepPlanned(-1) }
        ) { picker = .planned }
        if task.schedule == nil {
            ledgerRow(
                icon: "clock", label: "Time",
                value: time.map(Self.timeText) ?? "None",
                identifier: "editor-time",
                next: { stepTime(1) }, previous: { stepTime(-1) }
            ) {
                setSuggestedTime()
                picker = .time
            }
        }
        if let conflict {
            Text(conflict)
                .font(TypeScale.caption)
                .foregroundStyle(Color.overdue)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 6)
                .accessibilityIdentifier("editor-conflict")
        }
        ledgerRow(
            icon: "flag", label: "Deadline",
            value: deadline?.text ?? "None",
            identifier: "editor-deadline",
            next: { stepDeadline(1) }, previous: { stepDeadline(-1) }
        ) { picker = .deadline }
        ledgerRow(
            icon: "hourglass", label: "Estimate",
            value: estimate.map(durationText) ?? "None",
            identifier: "editor-estimate",
            next: { cycleEstimate(1) }, previous: { cycleEstimate(-1) }
        ) { picker = .estimate }
        ledgerRow(
            icon: "exclamationmark", label: "Priority",
            value: priority.label,
            identifier: "editor-priority",
            next: { cyclePriority(1) }, previous: { cyclePriority(-1) }
        ) { picker = .priority }
        repeatRow
        tagsRow
    }

    private var notesField: some View {
        ZStack(alignment: .topLeading) {
            if notes.isEmpty {
                Text("Notes")
                    .font(TypeScale.body)
                    .foregroundStyle(Color.secondaryText)
                    .padding(.top, 8)
                    .padding(.leading, 5)
                    .allowsHitTesting(false)
            }
            TextEditor(text: $notes)
                .font(TypeScale.body)
                .foregroundStyle(Color.ink)
                .scrollContentBackground(.hidden)
                .accessibilityIdentifier("editor-notes")
        }
        .frame(height: Look.isGlow ? 92 : 54)
        .padding(.horizontal, Look.isGlow ? 13 : 7)
        .padding(.vertical, Look.isGlow ? 6 : 0)
        .fieldSurface(radius: Radius.tile, glow: 22)
        .overlay {
            if !Look.isGlow {
                RoundedRectangle(cornerRadius: Radius.tile, style: .continuous)
                    .strokeBorder(Color.hairline, lineWidth: 1)
            }
        }
    }

    /// Icon and name at the start of a row.
    @ViewBuilder
    private func rowName(_ name: String, icon: String) -> some View {
        Image(systemName: icon)
            .font(TypeScale.icon(.row))
            .foregroundStyle(Color.secondaryText)
            .frame(width: Look.isGlow ? 26 : 20)
            .accessibilityHidden(true)
        if Look.isGlow {
            Text(name)
                .font(TypeScale.body)
                .foregroundStyle(Color.ink)
                .fixedSize()
        } else {
            Text(name.uppercased())
                .font(TypeScale.micro)
                .tracking(1.2)
                .foregroundStyle(Color.secondaryText)
                .frame(width: 82, alignment: .leading)
                .lineLimit(1)
        }
    }

    // MARK: Ledger rows

    private func ledgerRow(
        icon: String, label: String, value: String, identifier: String,
        next: @escaping () -> Void, previous: @escaping () -> Void,
        tap: @escaping () -> Void
    ) -> some View {
        AutomaticSwipeRow(
            right: AutomaticSwipeAction(
                title: "Next \(label.lowercased())", symbol: "chevron.right",
                tint: .indigo, perform: next
            ),
            left: AutomaticSwipeAction(
                title: "Previous \(label.lowercased())", symbol: "chevron.left",
                tint: .indigo, perform: previous
            ),
            tapTitle: "Choose \(label.lowercased())…",
            onTap: tap,
            spokenLabel: "\(label), \(value)", identifier: identifier
        ) {
            HStack(spacing: 10) {
                rowName(label, icon: icon)
                Spacer(minLength: 0)
                Text(value)
                    .font(Look.isGlow ? TypeScale.callout : TypeScale.calloutSemibold)
                    .foregroundStyle(Look.isGlow ? Color.secondaryText : Color.ink)
                    .monospacedDigit()
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(minHeight: Look.isGlow ? 50 : 44)
            .ledgerSurface()
        }
    }

    /// Repetition is its own editor, so this row only taps (a
    /// completed task cannot start repeating; the core refuses).
    private var repeatRow: some View {
        Button {
            if !live.isCompleted { showsRepetition = true }
        } label: {
            HStack(spacing: 10) {
                rowName("Repeat", icon: "repeat")
                Spacer(minLength: 0)
                Text(live.schedule == nil ? "Never" : "Repeating")
                    .font(Look.isGlow ? TypeScale.callout : TypeScale.calloutSemibold)
                    .foregroundStyle(live.isCompleted || Look.isGlow ? Color.secondaryText : Color.ink)
                    .lineLimit(1)
                if !live.isCompleted {
                    Image(systemName: "chevron.right")
                        .font(TypeScale.captionSemibold)
                        .foregroundStyle(Color.secondaryText)
                        .accessibilityHidden(true)
                }
            }
            .frame(minHeight: Look.isGlow ? 50 : 44)
            .ledgerSurface()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("editor-repeat")
        .accessibilityLabel(
            live.isCompleted
                ? "Repeat, \(live.schedule == nil ? "never" : "repeating"). A completed task cannot change repetition."
                : "Repeat, \(live.schedule == nil ? "never" : "repeating"). Opens the repetition editor."
        )
    }

    /// Tags, edited as typed in capture: `+errands +home`. One line, in
    /// the same card as the ledger rows; the field is the display, so
    /// what is shown is exactly what will be parsed on save.
    private var tagsRow: some View {
        HStack(spacing: 10) {
            rowName("Tags", icon: Glyph.tag)
            TextField("+errands +home", text: $tagsText)
                .font(Look.isGlow ? TypeScale.callout : TypeScale.calloutSemibold)
                .foregroundStyle(parsedTags == nil && Look.isGlow ? Color.overdue : Color.ink)
                .multilineTextAlignment(Look.isGlow ? .trailing : .leading)
                .lineLimit(1)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .submitLabel(.done)
                .accessibilityIdentifier("editor-tags")
                .accessibilityLabel("Tags, separated by spaces, each starting with plus")
        }
        .frame(minHeight: Look.isGlow ? 50 : 44)
        .ledgerSurface(edge: parsedTags == nil ? Color.overdue : Color.hairline)
    }

    // MARK: Subtasks

    private var subtaskSection: some View {
        let rows = model.subtasks(of: task.id)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text("SUBTASKS")
                    .font(TypeScale.micro)
                    .tracking(1.4)
                    .foregroundStyle(Color.secondaryText)
                Spacer(minLength: 0)
                if !rows.isEmpty {
                    Text("\(rows.filter { $0.task.isCompleted }.count)/\(rows.count)")
                        .font(TypeScale.caption)
                        .foregroundStyle(Color.secondaryText)
                        .monospacedDigit()
                }
            }
            ScrollView {
                VStack(spacing: 6) {
                    ForEach(rows) { row in
                        subtaskRow(row)
                    }
                    if rows.isEmpty {
                        Text("None yet. Add one below.")
                            .font(TypeScale.caption)
                            .foregroundStyle(Color.secondaryText)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 2)
                    }
                }
            }
            .frame(minHeight: 44, maxHeight: .infinity)
            HStack(spacing: 8) {
                TextField("Add subtask", text: $newSubtask)
                    .font(TypeScale.body)
                    .lineLimit(1)
                    .submitLabel(.done)
                    .onSubmit { addSubtask() }
                    .accessibilityIdentifier("editor-add-subtask")
                Button {
                    addSubtask()
                } label: {
                    Image(systemName: "plus")
                        .font(TypeScale.icon(16))
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.ink)
                .accessibilityLabel("Add subtask")
            }
            .padding(.leading, 12)
            .background(Color.card, in: RoundedRectangle(cornerRadius: Radius.tile, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Radius.tile, style: .continuous)
                    .strokeBorder(Color.hairline, lineWidth: 1)
            }
        }
        .frame(maxHeight: .infinity)
    }

    private func subtaskRow(_ row: TaskRow) -> some View {
        let done = row.task.isCompleted
        return AutomaticSwipeRow(
            right: AutomaticSwipeAction(
                title: done ? "Reopen \(row.task.title)" : "Complete \(row.task.title)",
                symbol: done ? "arrow.uturn.backward" : "checkmark",
                tint: done ? .indigo : Color.actionComplete
            ) {
                Task { await model.setCompleted(row, !done, undoable: true) }
            },
            left: AutomaticSwipeAction(
                title: "Delete \(row.task.title) to Trash",
                symbol: "trash",
                tint: Color.actionDelete
            ) {
                Task { await model.trash(row) }
            },
            tapTitle: done ? "Reopen" : "Complete",
            onTap: { Task { await model.setCompleted(row, !done, undoable: true) } },
            spokenLabel: "\(row.task.title)\(done ? ", completed" : "")",
            identifier: "editor-subtask"
        ) {
            HStack(spacing: 10) {
                if Look.isGlow {
                    GlowCheckbox(isDone: done)
                } else {
                    Circle()
                        .strokeBorder(done ? Color.clear : Color.secondaryText, lineWidth: 1.4)
                        .background(Circle().fill(done ? Color.green : Color.clear))
                        .frame(width: 12, height: 12)
                        .accessibilityHidden(true)
                }
                Text(row.task.title)
                    .font(TypeScale.callout)
                    .strikethrough(done)
                    .foregroundStyle(done ? Color.secondaryText : Color.ink)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
                if let estimate = row.task.estimatedDuration {
                    Text(durationText(estimate))
                        .font(TypeScale.caption)
                        .foregroundStyle(Color.secondaryText)
                        .monospacedDigit()
                }
            }
            .frame(minHeight: Look.isGlow ? 50 : 44)
            .ledgerSurface()
        }
    }

    private func addSubtask() {
        Task { await addTypedSubtask() }
    }

    /// Adds what is in the subtask field, if anything. False if it
    /// could not be added; it then stays in the field.
    @discardableResult
    private func addTypedSubtask() async -> Bool {
        let title = newSubtask
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return true }
        newSubtask = ""
        problem = await model.addSubtask(to: live, title: title)
        if problem != nil { newSubtask = title }
        return problem == nil
    }

    private func save() {
        guard let tags = parsedTags else {
            problem = "That tag cannot be used. Tags look like +errands: a letter, then letters, numbers, - or _. Nothing was changed."
            return
        }
        saving = true
        Task {
            let failure = await model.saveTaskEdits(live, AppModel.TaskEdits(
                title: title, notes: notes, categoryID: categoryID,
                projectID: projectID, plannedDay: plannedDay,
                deadline: deadline, estimatedDuration: estimate,
                priority: priority, tags: tags,
                placement: placement, bookingID: booking?.id
            ))
            if let failure {
                problem = failure
            } else if await addTypedSubtask() {
                dismiss()
            }
            saving = false
        }
    }

    // MARK: Swipe cycling / stepping

    private func cycled<T: Equatable>(_ options: [T], current: T, by step: Int) -> T {
        guard !options.isEmpty else { return current }
        let index = options.firstIndex(of: current) ?? 0
        return options[(index + step + options.count) % options.count]
    }

    private func cycleArea(_ step: Int) {
        categoryID = cycled([nil] + model.categories.map { Optional($0.id) },
                            current: categoryID, by: step)
    }

    /// A subtask is always in its parent's project. Moving it alone
    /// would take it away from its parent.
    private func canChangeProject() -> Bool {
        guard live.parentTaskID != nil else { return true }
        problem = "A subtask stays in its parent's project."
        return false
    }

    private func cycleProject(_ step: Int) {
        guard canChangeProject() else { return }
        projectID = cycled([nil] + model.projects.map { Optional($0.id) },
                           current: projectID, by: step)
    }

    private static func timeText(_ minutes: Int) -> String {
        let day = LocalDay(containing: Date(), in: .current)
        let date = try? LocalDateTime(day: day, hour: minutes / 60, minute: minutes % 60).date(in: .current)
        return date?.timeText ?? ""
    }

    /// A time needs a day. The first one is at nine, or at the next full hour if that has passed.
    private func setSuggestedTime() {
        guard time == nil else { return }
        let day = plannedDay ?? model.todayDay
        plannedDay = day
        time = (day.suggestedHour(usual: 9, now: Date(), in: .current) ?? 23) * 60
    }

    private func stepTime(_ step: Int) {
        guard let time else {
            if step > 0 { setSuggestedTime() }
            return
        }
        let next = (time / 15 + step) * 15
        self.time = next < 0 ? nil : min(next, 23 * 60 + 45)
    }

    private var timePicker: some View {
        VStack(spacing: 12) {
            DatePicker(
                "Time",
                selection: Binding(
                    get: { start ?? Date() },
                    set: { date in
                        let chosen = LocalDateTime(date, in: .current)
                        time = chosen.hour * 60 + chosen.minute
                    }
                ),
                displayedComponents: .hourAndMinute
            )
            .datePickerStyle(.wheel)
            .labelsHidden()
            Button("No time", role: .destructive) {
                time = nil
                picker = nil
            }
            .frame(minHeight: 44)
            Spacer(minLength: 0)
        }
        .padding(Spacing.xl)
    }

    private func setDay(_ day: LocalDay?) {
        plannedDay = day
        if day == nil { time = nil }
    }

    private func stepPlanned(_ step: Int) {
        if let plannedDay {
            let next = plannedDay.adding(days: step)
            setDay((step < 0 && plannedDay <= model.todayDay) ? nil : next)
        } else if step > 0 {
            plannedDay = model.todayDay
        }
    }

    private func stepDeadline(_ step: Int) {
        guard let deadline else {
            if step > 0 { self.deadline = Deadline(due: .day(model.todayDay)) }
            return
        }
        switch deadline.due {
        case .day(let day):
            if step < 0, day <= model.todayDay {
                self.deadline = nil
            } else {
                self.deadline = Deadline(due: .day(day.adding(days: step)), isHard: deadline.isHard)
            }
        case .moment:
            self.deadline = deadline.moved(byDays: step, in: .current)
        }
    }

    private func cycleEstimate(_ step: Int) {
        estimate = step > 0
            ? EstimateSteps.next(after: estimate)
            : EstimateSteps.previous(before: estimate)
    }

    private func cyclePriority(_ step: Int) {
        priority = cycled(Priority.allCases, current: priority, by: step)
    }

    // MARK: Pickers (the tap alternative)

    // Apart from the sheet and with their types written out: together
    // they take the compiler too long.
    private var areaOptions: [(String, UUID?)] {
        var options: [(String, UUID?)] = [("None", nil)]
        for category in model.categories { options.append((category.name, category.id)) }
        return options
    }

    private var projectOptions: [(String, UUID?)] {
        var options: [(String, UUID?)] = [("None", nil)]
        for project in model.projects { options.append((project.title, project.id)) }
        return options
    }

    private var estimateOptions: [(String, TimeInterval?)] {
        var options: [(String, TimeInterval?)] = [("None", nil)]
        for length in EstimateSteps.all { options.append((durationText(length), length)) }
        return options
    }

    private var priorityOptions: [(String, Priority)] {
        Priority.allCases.map { priority in (priority.label, priority) }
    }

    @ViewBuilder
    private func pickerSheet(_ kind: PickerKind) -> some View {
        NavigationStack {
            Group {
                switch kind {
                case .area:
                    choiceList(
                        options: areaOptions,
                        selected: categoryID
                    ) { categoryID = $0 }
                case .project:
                    choiceList(
                        options: projectOptions,
                        selected: projectID
                    ) { projectID = $0 }
                case .planned:
                    dayPicker(day: plannedDay) { setDay($0) }
                case .time:
                    timePicker
                case .deadline:
                    deadlinePicker
                case .estimate:
                    choiceList(
                        options: estimateOptions,
                        selected: estimate
                    ) { estimate = $0 }
                case .priority:
                    choiceList(
                        options: priorityOptions,
                        selected: priority
                    ) { priority = $0 }
                }
            }
            .background(PageBackground())
            .navigationTitle(kind.rawValue.capitalized)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { picker = nil }
                }
            }
        }
    }

    private func choiceList<T: Equatable>(
        options: [(String, T)], selected: T, choose: @escaping (T) -> Void
    ) -> some View {
        ScrollView {
            VStack(spacing: 0) {
                ForEach(Array(options.enumerated()), id: \.offset) { index, option in
                    if index > 0 { Divider().padding(.leading, Look.isGlow ? 0 : 16) }
                    Button {
                        choose(option.1)
                        picker = nil
                    } label: {
                        HStack {
                            Text(option.0)
                                .font(TypeScale.body)
                                .foregroundStyle(Color.ink)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                            if option.1 == selected {
                                Image(systemName: "checkmark")
                                    .font(TypeScale.icon(16))
                                    .foregroundStyle(Color.ink)
                                    .accessibilityHidden(true)
                            }
                        }
                        .padding(.horizontal, Look.isGlow ? 4 : 16)
                        .frame(minHeight: 48)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, Spacing.l)
            .cardSurface()
            .padding(Spacing.xl)
        }
    }

    private func dayPicker(
        day: LocalDay?, choose: @escaping (LocalDay?) -> Void
    ) -> some View {
        VStack(spacing: 12) {
            DatePicker(
                "Day",
                selection: Binding(
                    get: { (day ?? model.todayDay).start(in: .current) },
                    set: { choose(LocalDay(containing: $0, in: .current)) }
                ),
                displayedComponents: .date
            )
            .datePickerStyle(.graphical)
            if day != nil {
                Button("No planned day", role: .destructive) {
                    choose(nil)
                    picker = nil
                }
                .frame(minHeight: 44)
            }
            Spacer(minLength: 0)
        }
        .padding(Spacing.xl)
    }

    private var deadlinePicker: some View {
        VStack(spacing: 12) {
            Toggle("All day", isOn: Binding(
                get: { deadline?.isAllDay ?? true },
                set: { allDay in
                    let day = deadline?.day ?? model.todayDay
                    deadline = allDay
                        ? Deadline(due: .day(day), isHard: deadline?.isHard ?? true)
                        : Deadline.timed(
                            on: day, hour: 17,
                            isHard: deadline?.isHard ?? true, in: .current
                        )
                }
            ))
            .font(TypeScale.body)
            .frame(minHeight: 44)
            .glowSwitch()
            DatePicker(
                "Deadline",
                selection: Binding(
                    get: {
                        switch deadline?.due {
                        case .moment(let date): date
                        case .day(let day): day.start(in: .current)
                        case nil: model.todayDay.start(in: .current)
                        }
                    },
                    set: { date in
                        deadline = (deadline?.isAllDay ?? true)
                            ? Deadline(
                                due: .day(LocalDay(containing: date, in: .current)),
                                isHard: deadline?.isHard ?? true
                              )
                            : Deadline(due: .moment(date), isHard: deadline?.isHard ?? true)
                    }
                ),
                displayedComponents: (deadline?.isAllDay ?? true) ? .date : [.date, .hourAndMinute]
            )
            .datePickerStyle(.graphical)
            if deadline != nil {
                Button("No deadline", role: .destructive) {
                    deadline = nil
                    picker = nil
                }
                .frame(minHeight: 44)
            }
            Spacer(minLength: 0)
        }
        .padding(Spacing.xl)
    }
}

// MARK: - History ledger
//
// Day sections, filter stamps, one fixed row grid. Swipe a row
// either way and it undoes itself automatically on release — soft
// indigo wash, one light undo icon, nothing revealed to press.
// Swiping an undone row redoes it (undoing the undo; the core keeps
// both rows). A row changed since, or erased, refuses with the
// reason inline. Tap and long-press/VoiceOver do the same.

struct HistorySheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var snapshot = AppModel.HistorySnapshot()
    @State private var filter: Filter = .all
    @State private var problem: String?
    @State private var busy: Set<UUID> = []
    @State private var loaded = false

    enum Filter: String, CaseIterable, Identifiable {
        case all = "All"
        case tasks = "Tasks"
        case focus = "Focus"
        case deleted = "Deleted"
        var id: Self { self }
    }

    private var visible: [HistoryEntry] {
        snapshot.entries.filter { entry in
            switch filter {
            case .all: true
            case .tasks:
                entry.action.hasPrefix("task") || entry.action.hasPrefix("occurrence")
            case .focus: entry.action.hasPrefix("focus")
            case .deleted:
                entry.action == "movedToTrash" || entry.action == "deletedPermanently"
                    || entry.action == "restored"
            }
        }
    }

    private var sections: [(day: LocalDay, entries: [HistoryEntry])] {
        Dictionary(grouping: visible) {
            LocalDay(containing: $0.date, in: .current)
        }
        .map { (day: $0.key, entries: $0.value) }
        .sorted { $0.day > $1.day }
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 10) {
                if Look.isGlow {
                    GlowSegments(options: Filter.allCases.map { ($0.rawValue, $0) }, selection: $filter)
                } else {
                HStack(spacing: 6) {
                    ForEach(Filter.allCases) { item in
                        Button {
                            filter = item
                        } label: {
                            Text(item.rawValue)
                                .font(TypeScale.captionSemibold)
                                .foregroundStyle(filter == item ? Color.page : Color.ink)
                                .padding(.horizontal, 12)
                                .frame(minHeight: 36)
                                .background(
                                    filter == item ? Color.ink : Color.pill,
                                    in: Capsule()
                                )
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("history-filter-\(item.rawValue.lowercased())")
                        .accessibilityAddTraits(filter == item ? .isSelected : [])
                    }
                    Spacer(minLength: 0)
                }
                }

                if let problem {
                    Text(problem)
                        .font(TypeScale.caption)
                        .foregroundStyle(Color.overdue)
                        .lineLimit(2)
                }

                if loaded, visible.isEmpty {
                    EmptyStateView(
                        systemImage: "arrow.uturn.backward",
                        headline: "Nothing here",
                        subtitle: filter == .all
                            ? "Changes you make will appear here, newest first. Swipe one to undo it."
                            : "Nothing under \(filter.rawValue) yet."
                    )
                    .frame(maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: Look.isGlow ? 24 : 14) {
                            ForEach(sections, id: \.day) { section in
                                if Look.isGlow { glowDay(section.day, section.entries) } else {
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                                        // 22pt is below the Didot floor:
                                        // SF title, same size/weight feel.
                                        Text("\(section.day.day)")
                                            .font(TypeScale.title)
                                            .foregroundStyle(Color.ink)
                                            .monospacedDigit()
                                        Text(section.day.shortText.uppercased())
                                            .font(TypeScale.micro)
                                            .tracking(1.4)
                                            .foregroundStyle(Color.secondaryText)
                                        Rectangle()
                                            .fill(Color.hairline)
                                            .frame(height: 1)
                                    }
                                    ForEach(section.entries) { entry in
                                        historyRow(entry)
                                    }
                                }
                                }
                            }
                        }
                        .padding(.bottom, 8)
                    }
                }

                Text(Look.isGlow ? "Swipe or tap a row to undo it, and again to redo it" : "Swipe a row either way to undo it · swipe again to redo")
                    .font(TypeScale.caption)
                    .foregroundStyle(Color.secondaryText)
                    .frame(maxWidth: .infinity)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, Spacing.screenInset)
            .padding(.vertical, Spacing.m)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(PageBackground())
            .navigationTitle("History")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .task { await reload() }
        .feedbackHost(showsUndo: false)
    }

    private func glowDay(_ day: LocalDay, _ entries: [HistoryEntry]) -> some View {
        let date = day.start(in: .current)
        return VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: date.formatted(.dateTime.weekday(.wide).month(.wide).day()))
            GlowGroup {
                ForEach(entries) { historyRow($0) }
            }
        }
    }

    private func reload() async {
        snapshot = await model.loadHistory()
        loaded = true
    }

    /// What swiping this row would do: the entry to toggle (the last
    /// undo or redo of this change), the verb, and whether the core
    /// still allows it.
    private func toggle(for entry: HistoryEntry)
        -> (target: HistoryEntry, verb: String, available: Bool, undone: Bool)
    {
        let toggle = snapshot.toggles.toggle(for: entry)
        return (toggle.target, toggle.isRedo ? "Redo" : "Undo",
                snapshot.undoStates[toggle.target.id] == .available, toggle.isUndone)
    }

    private func historyRow(_ entry: HistoryEntry) -> some View {
        let action = toggle(for: entry)
        let presentation = Self.presentation(entry)
        let perform = {
            guard !busy.contains(entry.id) else { return }
            guard action.available else {
                problem = snapshot.undoStates[action.target.id] == .erased
                    ? "That was deleted permanently, so it cannot be \(action.verb.lowercased())ne."
                    : "That can no longer be \(action.verb.lowercased())ne, because it was changed since."
                return
            }
            busy.insert(entry.id)
            Task {
                problem = await model.toggleHistory(action.target)
                busy.remove(entry.id)
                await reload()
            }
        }
        let swipe = AutomaticSwipeAction(
            title: "\(action.verb) \(presentation.title)",
            symbol: action.verb == "Undo" ? "arrow.uturn.backward" : "arrow.uturn.forward",
            tint: .indigo,
            perform: perform
        )
        return AutomaticSwipeRow(
            right: swipe, left: swipe,
            tapTitle: action.verb, onTap: perform,
            spokenLabel: "\(presentation.title)\(action.undone ? ", undone" : ""), \(entry.date.timeText)",
            identifier: "history-row"
        ) {
            HStack(spacing: 10) {
                if Look.isGlow {
                    Image(systemName: presentation.symbol)
                        .font(TypeScale.icon(18))
                        .foregroundStyle(Color.secondaryText)
                        .frame(width: 26)
                        .accessibilityHidden(true)
                } else {
                Image(systemName: presentation.symbol)
                    .font(TypeScale.icon(.badge))
                    .foregroundStyle(presentation.tint)
                    .frame(width: 30, height: 30)
                    .background(presentation.tint.opacity(0.14),
                                in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(presentation.title)
                        .font(TypeScale.calloutMedium)
                        .strikethrough(action.undone)
                        .foregroundStyle(action.undone ? Color.secondaryText : Color.ink)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    if let subtitle = presentation.subtitle {
                        Text(subtitle)
                            .font(TypeScale.caption)
                            .foregroundStyle(Color.secondaryText)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
                Spacer(minLength: 0)
                if Look.isGlow {
                    // Lit only where it can still be done.
                    if action.available {
                        Text(action.verb)
                            .font(TypeScale.subhead)
                            .foregroundStyle(GlowColor.link)
                    }
                } else if action.undone {
                    Text("UNDONE")
                        .font(TypeScale.micro)
                        .tracking(0.8)
                        .foregroundStyle(Color.indigo)
                } else if entry.undoes != nil {
                    Text(snapshot.toggles.isUndo(entry) ? "UNDO" : "REDO")
                        .font(TypeScale.micro)
                        .tracking(0.8)
                        .foregroundStyle(Color.secondaryText)
                }
                Text(entry.date.timeText)
                    .font(TypeScale.caption)
                    .foregroundStyle(Color.secondaryText)
                    .monospacedDigit()
                    .lineLimit(1)
                    .frame(width: 64, alignment: .trailing)
            }
            .frame(minHeight: Look.isGlow ? 56 : 48)
            .ledgerSurface()
            .opacity(busy.contains(entry.id) ? 0.55 : 1)
        }
    }

    // MARK: Entry wording

    private struct Presentation {
        let title: String
        let subtitle: String?
        let symbol: String
        let tint: Color
    }

    private static func presentation(_ entry: HistoryEntry) -> Presentation {
        let name = recordName(entry)
        let verb: (String, String, Color) = switch entry.action {
        case "taskCreated": ("Created", "plus", .green)
        case "taskCompleted": ("Completed", "checkmark", Color.actionComplete)
        case "taskReopened": ("Reopened", "arrow.uturn.backward", .indigo)
        case "taskEdited": ("Edited", "pencil", .indigo)
        case "taskEstimateSet": ("Estimate set", "clock", .indigo)
        case "taskRescheduled": ("Rescheduled", "sunrise", .indigo)
        case "taskMoved": ("Moved", "folder", .indigo)
        case "taskReordered": ("Reordered", "arrow.up.arrow.down", .secondaryText)
        case "taskArchived", "projectArchived": ("Archived", "archivebox", .brown)
        case "taskUnarchived", "projectUnarchived": ("Unarchived", "tray.and.arrow.up", .brown)
        case "taskRepetitionChanged", "routineChanged": ("Repetition changed", "repeat", .purple)
        case "occurrenceCompleted": ("Occurrence completed", "checkmark", Color.actionComplete)
        case "occurrenceSkipped": ("Occurrence skipped", "forward.end", .secondaryText)
        case "occurrenceUndone": ("Occurrence reopened", "arrow.uturn.backward", .indigo)
        case "occurrenceMoved", "seriesShiftedOneDayLater": ("Occurrence moved", "sunrise", .indigo)
        case "occurrenceCorrectedInPast": ("Past corrected", "clock.arrow.circlepath", .orange)
        case "movedToTrash": ("Deleted to Trash", "trash", Color.actionDelete)
        case "restored": ("Restored", "arrow.uturn.backward", .green)
        case "deletedPermanently": ("Deleted permanently", "trash.slash", Color.actionDelete)
        case "focusStarted": ("Focus started", "scope", .orange)
        case "focusPaused": ("Focus paused", "pause", .orange)
        case "focusResumed": ("Focus resumed", "play", .orange)
        case "focusExtended": ("Focus extended", "plus.circle", .orange)
        case "focusFinished": ("Focus finished", "checkmark", .orange)
        case "dependencyAdded": ("Link added", "link", .indigo)
        case "dependencyRemoved": ("Link removed", "link", .secondaryText)
        case "reminderCreated": ("Reminder set", "bell", .orange)
        case "workBlockMoved": ("Moved", "calendar", .blue)
        case "workBlockEdited": ("Edited", "calendar", .blue)
        case "workBlockAdded": ("Work block added", "calendar", .blue)
        case "projectMoved": ("Moved to another area", "tag", .indigo)
        case "categoryChanged", "projectChanged": ("Changed", "pencil", .indigo)
        case "categoryReordered": ("Areas reordered", "arrow.up.arrow.down", .secondaryText)
        case "workingHoursChanged": ("Working hours changed", "clock", .secondaryText)
        case "trashTimeChanged": ("Trash time changed", "trash", .secondaryText)
        case "writeBackKeepApple": ("Kept Apple version", "calendar", .blue)
        case "imported": ("Imported", "square.and.arrow.down", .green)
        default:
            entry.action.hasSuffix("Created")
                ? ("Created", "plus", .green)
                : ("Changed", "pencil", .secondaryText)
        }
        let title = name.map { "\(verb.0) \($0)" } ?? verb.0
        return Presentation(
            title: title,
            subtitle: entry.summary,
            symbol: verb.1, tint: verb.2
        )
    }

    /// The first named record the entry touched, after-state first
    /// (before-state for deletions). Erased records stay unnamed.
    private static func recordName(_ entry: HistoryEntry) -> String? {
        for change in entry.changes where !change.isErased {
            if let record = change.after ?? change.before,
               let name = name(of: record) {
                return "“\(name)”"
            }
        }
        return nil
    }

    private static func name(of record: Record) -> String? {
        switch record {
        case .category(let value): value.name
        case .task(let value): value.title
        case .project(let value): value.title
        case .routine(let value): value.title
        case .milestone, .dependency, .workBlock, .event, .workingHours,
             .reminder, .focusSession, .trashEntry: nil
        }
    }
}
