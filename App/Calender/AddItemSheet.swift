import SwiftUI
import Domain
import Application

/// The iPhone-style Event | Task sheet (flow mockup): round ×,
/// segmented Event/Task, round red check; title and notes fields;
/// project change and (task-only) tags; for a task, Date with a
/// red value, a switch and a graphical calendar, then Time with a
/// switch and a wheel; for an event, Starts/Ends date+time pills
/// and All-day; Repeat as a vertical scroll wheel.
///
/// Everything chosen here is stored honestly: a task is a real
/// task (a chosen time books its work block, Repeat is the real
/// recurrence), an event is a manual work block in the chosen
/// project — external event snapshots are never fabricated, so
/// an event carries no notes, tags or repeat, and the sheet says
/// so instead of silently dropping them. `+tag` typed in the
/// title still works; the explicit fields, not typed words,
/// decide project and dates.
struct AddItemSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var titleFocused: Bool

    private enum Kind: String, CaseIterable {
        case event = "Event"
        case task = "Task"
    }

    private enum RepeatChoice: String, CaseIterable, Identifiable {
        case never, daily, weekdays, weekly, monthly, yearly
        var id: Self { self }
        var title: String {
            switch self {
            case .never: "Never"
            case .daily: "Daily"
            case .weekdays: "Weekdays"
            case .weekly: "Weekly"
            case .monthly: "Monthly"
            case .yearly: "Yearly"
            }
        }
    }

    private enum Panel {
        case project, date, time, startDate, startTime
        case endDate, endTime, repeatChoice
    }

    /// Reminders/Calendar red, for values, the check and pickers.
    private static let paperRed = Color(red: 1, green: 0.23, blue: 0.19)
    /// The Glow design lights them instead.
    private static var red: Color { Look.isGlow ? GlowColor.link : paperRed }
    private static var problemRed: Color { Look.isGlow ? Color.overdue : paperRed }
    private static var text: Font { Look.isGlow ? TypeScale.body : .system(size: 17) }

    /// The event that is changed here; nil for something new.
    private let editing: ScheduledWorkBlock?
    @State private var kind: Kind
    @State private var title = ""
    @State private var notes = ""
    @State private var selectedProjectID: UUID?
    @State private var tags: [String] = []
    @State private var tagText = ""
    @State private var tagProblem: String?
    @State private var dateOn = true
    @State private var timeOn: Bool
    @State private var day: Date
    @State private var time: Date
    @State private var eventStart: Date
    @State private var eventEnd: Date
    @State private var allDay = false
    @State private var repeatChoice: RepeatChoice = .never
    /// The graphical calendar starts open, as in the mockup.
    @State private var panel: Panel?
    @State private var isSaving = false
    @State private var confirmsDiscard = false
    /// Set once the task itself is saved, so a repeat/block
    /// failure can be shown without the check creating a second
    /// task; pressing it again just closes.
    @State private var savedTaskID: UUID?
    @State private var saveProblem: String?

    /// - Parameters:
    ///   - projectID: The project the sheet was opened from; the
    ///     Project row can change it (or clear it).
    ///   - initialDay: Pre-dated from the day summary / calendar:
    ///     the task's date and the event's starts/ends land here.
    ///   - startsAsEvent: Opens on Event instead of Task.
    init(projectID: UUID? = nil, initialDay: LocalDay? = nil, startsAsEvent: Bool = false) {
        editing = nil
        _kind = State(initialValue: startsAsEvent ? .event : .task)
        _panel = State(initialValue: startsAsEvent ? nil : .date)
        let base = (initialDay
            ?? LocalDay(containing: Date(), in: .current)).start(in: .current)
        _selectedProjectID = State(initialValue: projectID)
        _day = State(initialValue: base)
        // Never a time that has already passed. Late in the evening a
        // task for today starts without one.
        _time = State(initialValue: Self.suggested(9, on: base) ?? Self.at(hour: 9, on: base))
        _timeOn = State(initialValue: Self.suggested(9, on: base) != nil)
        let start = Self.suggested(10, on: base) ?? Self.at(hour: 23, on: base)
        _eventStart = State(initialValue: start)
        _eventEnd = State(initialValue: start.addingTimeInterval(3600))
    }

    /// Opens an event of this app to change it.
    init(editing block: ScheduledWorkBlock) {
        editing = block
        let isAllDay = block.isAllDaySpan
        // The last day itself, not the midnight after it.
        let end = isAllDay
            ? LocalDay(containing: block.endDate, in: .current).adding(days: -1).start(in: .current) : block.endDate
        _kind = State(initialValue: .event)
        _panel = State(initialValue: nil)
        _title = State(initialValue: block.title)
        _selectedProjectID = State(initialValue: block.projectID)
        _day = State(initialValue: block.startDate)
        _time = State(initialValue: block.startDate)
        _timeOn = State(initialValue: false)
        _eventStart = State(initialValue: isAllDay ? Self.at(hour: 10, on: block.startDate) : block.startDate)
        _eventEnd = State(initialValue: isAllDay ? Self.at(hour: 11, on: end) : end)
        _allDay = State(initialValue: isAllDay)
    }

    /// The usual hour on this day, or the next full hour if today is
    /// already past it; nil when today has none left.
    private static func suggested(_ hour: Int, on day: Date) -> Date? {
        LocalDay(containing: day, in: .current)
            .suggestedHour(usual: hour, now: Date(), in: .current)
            .map { at(hour: $0, on: day) }
    }

    private static func isSameTime(_ first: Date, _ second: Date) -> Bool {
        let parts: Set<Calendar.Component> = [.hour, .minute]
        return Calendar.current.dateComponents(parts, from: first)
            == Calendar.current.dateComponents(parts, from: second)
    }

    /// Something typed that closing would lose.
    private var hasUnsavedText: Bool {
        if let editing { return title != editing.title || !tags.isEmpty }
        return hasNewText
    }

    private var hasNewText: Bool {
        savedTaskID == nil && (!tags.isEmpty || [title, notes, tagText].contains {
            !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        })
    }

    private func close() {
        if hasUnsavedText { confirmsDiscard = true } else { dismiss() }
    }

    private static func at(hour: Int, on day: Date) -> Date {
        Calendar.current.date(
            bySettingHour: hour, minute: 0, second: 0, of: day
        ) ?? day
    }

    private var selectedProject: Project? {
        model.project(selectedProjectID)
    }

    /// The title with `+tag`s lifted out; every other typed word
    /// stays in the title, because the fields below decide the
    /// rest. Tags typed here join the tag row's chips.
    private var parsedTitle: (title: String, tags: [String]) {
        var entry = model.understood(title, plannedToday: false)
        for index in entry.parts.indices.reversed() {
            if case .tag = entry.parts[index].value { continue }
            entry.remove(index)
        }
        return (entry.title, entry.tags)
    }

    private var eventRangeIsValid: Bool {
        if allDay {
            return LocalDay(containing: eventEnd, in: .current)
                >= LocalDay(containing: eventStart, in: .current)
        }
        return eventEnd > eventStart
    }

    private var canSave: Bool {
        !parsedTitle.title.isEmpty && !isSaving
            && (kind == .task || eventRangeIsValid)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header
                titleField
                if editing == nil { notesField }
                projectGroup
                if kind == .task {
                    if Look.isGlow {
                        SectionHeader(title: "Date and time").padding(.top, 8)
                    } else {
                        Text("Date & Time")
                            .font(.system(size: 20, weight: .semibold))
                            .tracking(-0.4)
                            .padding(.top, 10)
                            .padding(.horizontal, 4)
                    }
                    taskWhenGroup
                } else {
                    eventWhenGroup
                        .padding(.top, 10)
                }
                if editing == nil { repeatGroup }
                if let saveProblem {
                    Label(saveProblem, systemImage: "exclamationmark.triangle")
                        .font(TypeScale.subhead)
                        .foregroundStyle(Self.problemRed)
                        .padding(.horizontal, 4)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 36)
        }
        .scrollIndicators(.hidden)
        .background(PageBackground())
        .liveTheme()
        .onAppear { titleFocused = editing == nil }
        .onChange(of: kind) { _, newKind in
            panel = newKind == .task ? .date : nil
            if newKind == .event {
                // Not stored for events; never carry them over
                // silently (the captions below say why).
                repeatChoice = .never
            }
        }
        .onChange(of: day) { old, new in
            // A suggested time follows the day; a chosen one stays.
            if let before = Self.suggested(9, on: old), Self.isSameTime(time, before),
               let after = Self.suggested(9, on: new) {
                time = after
            }
        }
        .onChange(of: eventStart) { old, start in
            // An event that exists keeps its length.
            if editing != nil { eventEnd += start.timeIntervalSince(old) }
            if !allDay, eventEnd <= start {
                eventEnd = start.addingTimeInterval(3600)
            }
        }
        .confirmationDialog(
            "Discard what you typed?", isPresented: $confirmsDiscard,
            titleVisibility: .visible
        ) {
            Button("Discard", role: .destructive) { dismiss() }
            Button("Keep Editing", role: .cancel) {}
        }
        // Swiping the sheet down would lose it without asking.
        .interactiveDismissDisabled(hasUnsavedText || isSaving)
        .feedbackHost()
        .accessibilityIdentifier("add-item-sheet")
    }

    // MARK: Header: × · Event|Task · red check

    private var header: some View {
        HStack(spacing: 14) {
            Button { close() } label: {
                Image(systemName: "xmark")
                    .font(TypeScale.icon(20))
                    .foregroundStyle(Color.ink)
                    .frame(width: 48, height: 48)
                    .background(Look.isGlow ? Color.clear : Color.pill, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")
            .accessibilityIdentifier("add-item-close")

            if editing != nil {
                Text("Event")
                    .font(TypeScale.bodyMedium)
                    .foregroundStyle(Color.ink)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .accessibilityAddTraits(.isHeader)
            } else if Look.isGlow {
                GlowSegments(options: Kind.allCases.map { ($0.rawValue, $0) }, selection: $kind)
            } else {
                Picker("Kind", selection: $kind) {
                    ForEach(Kind.allCases, id: \.self) { kind in
                        Text(kind.rawValue).tag(kind)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(height: 48)
                .accessibilityIdentifier("add-item-kind")
            }

            Button { save() } label: {
                Image(systemName: "checkmark")
                    .font(TypeScale.icon(20))
                    .foregroundStyle(canSave ? (Look.isGlow ? GlowColor.link : Color.white) : Color.secondaryText)
                    .frame(width: 48, height: 48)
                    .background(
                        Look.isGlow ? Color.clear : canSave ? Self.red : Color.pill, in: Circle()
                    )
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(!canSave)
            .accessibilityLabel(
                editing != nil ? "Save event" : savedTaskID == nil
                    ? "Add \(kind.rawValue.lowercased())" : "Done"
            )
            .accessibilityIdentifier("add-item-save")
        }
    }

    // MARK: Title / notes

    private var titleField: some View {
        TextField(
            kind == .task ? "Title or Describe Task" : "Title or Describe Event",
            text: $title
        )
        .font(Self.text)
        .foregroundStyle(Color.ink)
        .focused($titleFocused)
        .submitLabel(.done)
        .onSubmit { if canSave { save() } }
        .padding(.horizontal, 20)
        .frame(minHeight: 58)
        .fieldSurface(radius: 26)
        .accessibilityIdentifier("add-item-title")
    }

    @ViewBuilder
    private var notesField: some View {
        if kind == .task {
            TextField("Notes", text: $notes, axis: .vertical)
                .font(Self.text)
                .foregroundStyle(Color.ink)
                .lineLimit(1...4)
                .padding(.horizontal, 20)
                .padding(.vertical, 17)
                .fieldSurface(radius: 26)
        } else {
            // A work block has nowhere to keep notes; say so on
            // the field instead of accepting and dropping them.
            Text("Notes — not stored for events yet")
                .font(Self.text)
                .foregroundStyle(Color.secondaryText)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.vertical, 17)
                .fieldSurface(radius: 26)
                .accessibilityLabel(
                    "Notes are not stored for events yet"
                )
        }
    }

    // MARK: Project / tags

    private var projectGroup: some View {
        group {
            row(icon: Glyph.project, label: "Project") {
                Button {
                    toggle(.project)
                } label: {
                    HStack(spacing: 5) {
                        Text(selectedProject?.title ?? "No project")
                            .lineLimit(1)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(TypeScale.icon(12))
                    }
                    .font(Self.text)
                    .foregroundStyle(Color.secondaryText)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(
                    "Project, \(selectedProject?.title ?? "none"). Tap to change."
                )
            }
            if panel == .project {
                projectList
            }
            if kind == .task {
                divider
                tagsRow
            }
        }
    }

    private var projectList: some View {
        ScrollView {
            VStack(spacing: 0) {
                projectChoice(nil)
                ForEach(model.projects) { project in
                    projectChoice(project)
                }
            }
        }
        .frame(maxHeight: 220)
        .scrollIndicators(.hidden)
    }

    private func projectChoice(_ project: Project?) -> some View {
        Button {
            withAnimation(Motion.smooth(reduceMotion: reduceMotion)) {
                selectedProjectID = project?.id
                panel = nil
            }
        } label: {
            HStack(spacing: 10) {
                Circle()
                    .fill(
                        project.map {
                            Color.fill(
                                hex: model.category($0.categoryID)?.colorHex
                                    ?? $0.colorHex
                            )
                        } ?? Color.secondaryText.opacity(0.4)
                    )
                    .frame(width: 9, height: 9)
                Text(project?.title ?? "No project")
                    .font(Self.text)
                    .foregroundStyle(Color.ink)
                    .lineLimit(1)
                Spacer(minLength: 8)
                if let project, let area = model.category(project.categoryID) {
                    Text(area.name)
                        .font(TypeScale.subhead)
                        .foregroundStyle(Color.secondaryText)
                        .lineLimit(1)
                }
                if selectedProjectID == project?.id {
                    Image(systemName: "checkmark")
                        .font(TypeScale.icon(15))
                        .foregroundStyle(Color.ink)
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(
            selectedProjectID == project?.id ? [.isSelected] : []
        )
    }

    private var tagsRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            row(icon: Glyph.tag, label: "Tags") {
                TextField("+ tag", text: $tagText)
                    .font(Self.text)
                    .foregroundStyle(Color.ink)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 92)
                    .submitLabel(.done)
                    .onSubmit { commitTag() }
                    .onChange(of: tagText) { _, text in
                        // A comma or space ends a tag, as in the
                        // mockup; tags themselves hold neither.
                        if text.contains(",") || text.contains(" ") {
                            tagText = text
                                .replacingOccurrences(of: ",", with: "")
                                .replacingOccurrences(of: " ", with: "")
                            commitTag()
                        }
                    }
                    .accessibilityLabel("Add a tag")
                    .accessibilityIdentifier("add-item-tag")
            }
            if !tags.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 6) {
                        ForEach(tags, id: \.self) { tag in
                            HStack(spacing: 4) {
                                Text("+\(tag)")
                                    .font(TypeScale.subhead)
                                Button {
                                    tags.removeAll { $0 == tag }
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(TypeScale.icon(11))
                                        .frame(minWidth: 28, minHeight: 28)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Remove tag \(tag)")
                            }
                            .foregroundStyle(Color.ink)
                            .padding(.leading, 11)
                            .padding(.trailing, 4)
                            .background(
                                Color.pill, in: Capsule()
                            )
                            .overlay {
                                Capsule().strokeBorder(
                                    Color.hairline, lineWidth: 1
                                )
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
                .scrollIndicators(.hidden)
                .padding(.leading, 40)
            }
            if let tagProblem {
                Text(tagProblem)
                    .font(TypeScale.caption)
                    .foregroundStyle(Self.problemRed)
                    .padding(.leading, 40)
            }
        }
        .padding(.vertical, 4)
    }

    private func commitTag() {
        let raw = tagText.trimmingCharacters(in: .whitespaces)
        tagText = ""
        guard !raw.isEmpty else { return }
        guard let tag = TaskItem.normalizedTag(raw) else {
            tagProblem = "Tags look like +errands: a letter, then "
                + "letters, numbers, - or _."
            return
        }
        tagProblem = nil
        if !tags.contains(tag) { tags.append(tag) }
    }

    // MARK: Task date & time

    private var taskWhenGroup: some View {
        group {
            row(icon: "calendar", label: "Date", value: dateOn
                ? day.formatted(
                    .dateTime.weekday(.wide).month(.wide).day().year()
                )
                : "No date"
            ) {
                Toggle("Date", isOn: Binding(
                    get: { dateOn },
                    set: { on in
                        dateOn = on
                        if !on { timeOn = false }
                        panel = on ? .date : nil
                    }
                ))
                .labelsHidden()
                .tint(.green)
            }
            if dateOn, panel == .date {
                graphicalCalendar(selection: $day)
            }
            divider
            row(icon: "clock", label: "Time", value: timeOn
                ? time.formatted(date: .omitted, time: .shortened)
                : "No time"
            ) {
                Toggle("Time", isOn: Binding(
                    get: { timeOn },
                    set: { on in
                        timeOn = on
                        // A time needs its date (Reminders does
                        // the same): turning Time on turns Date on.
                        if on { dateOn = true }
                        panel = on ? .time : nil
                    }
                ))
                .labelsHidden()
                .tint(.green)
            }
            if timeOn, panel == .time {
                timeWheel(selection: $time)
            }
        }
    }

    // MARK: Event starts / ends / all-day

    private var eventWhenGroup: some View {
        group {
            eventRow(label: "Starts", date: eventStart, time: eventStart,
                     datePanel: .startDate, timePanel: .startTime)
            if panel == .startDate {
                graphicalCalendar(selection: dateOnly($eventStart))
            }
            if panel == .startTime, !allDay {
                timeWheel(selection: timeOnly($eventStart))
            }
            divider
            eventRow(label: "Ends", date: eventEnd, time: eventEnd,
                     datePanel: .endDate, timePanel: .endTime)
            if panel == .endDate {
                graphicalCalendar(selection: dateOnly($eventEnd))
            }
            if panel == .endTime, !allDay {
                timeWheel(selection: timeOnly($eventEnd))
            }
            divider
            row(icon: nil, label: "All-day") {
                Toggle("All-day", isOn: Binding(
                    get: { allDay },
                    set: { on in
                        allDay = on
                        if on, panel == .startTime || panel == .endTime {
                            panel = nil
                        }
                    }
                ))
                .labelsHidden()
                .tint(.green)
            }
            if !eventRangeIsValid {
                Text("Ends must be after Starts.")
                    .font(TypeScale.caption)
                    .foregroundStyle(Self.problemRed)
                    .padding(.bottom, 10)
            }
        }
    }

    private func eventRow(
        label: String, date: Date, time: Date,
        datePanel: Panel, timePanel: Panel
    ) -> some View {
        HStack(spacing: 10) {
            Text(label)
                .font(Self.text)
                .foregroundStyle(Color.ink)
            Spacer(minLength: 8)
            pill(
                date.formatted(
                    .dateTime.month(.abbreviated).day().year()
                ),
                isOn: panel == datePanel
            ) { toggle(datePanel) }
            if !allDay {
                pill(
                    time.formatted(date: .omitted, time: .shortened),
                    isOn: panel == timePanel
                ) { toggle(timePanel) }
            }
        }
        .frame(minHeight: 58)
        .accessibilityElement(children: .contain)
    }

    private func pill(
        _ text: String, isOn: Bool, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(text)
                .font(Self.text)
                .monospacedDigit()
                .foregroundStyle(isOn ? Self.red : Color.ink)
                .lineLimit(1)
                .padding(.horizontal, 15)
                .frame(minHeight: 38)
                .background {
                    if Look.isGlow {
                        GlowBuried(radius: 14).opacity(isOn ? 1 : 0)
                    } else {
                        Capsule().fill(Color.pill)
                    }
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? [.isSelected] : [])
    }

    // MARK: Repeat

    private var repeatGroup: some View {
        VStack(alignment: .leading, spacing: 6) {
            group {
                row(icon: "repeat", label: "Repeat") {
                    Button {
                        if kind == .task { toggle(.repeatChoice) }
                    } label: {
                        HStack(spacing: 5) {
                            Text(kind == .task ? repeatChoice.title : "Never")
                            Image(systemName: "chevron.up.chevron.down")
                                .font(TypeScale.icon(12))
                        }
                        .font(Self.text)
                        .foregroundStyle(Color.secondaryText)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(kind == .event)
                    .accessibilityLabel(
                        kind == .task
                            ? "Repeat, \(repeatChoice.title). Tap to change."
                            : "Repeat is not stored for events yet"
                    )
                }
                if kind == .task, panel == .repeatChoice {
                    Picker("Repeat", selection: $repeatChoice) {
                        ForEach(RepeatChoice.allCases) { choice in
                            Text(choice.title).tag(choice)
                        }
                    }
                    .pickerStyle(.wheel)
                    .labelsHidden()
                    .frame(height: 170)
                    .clipped()
                    .accessibilityIdentifier("add-item-repeat")
                }
            }
            if kind == .event {
                Text("Repeating events aren't stored yet — Repeat applies to tasks.")
                    .font(TypeScale.caption)
                    .foregroundStyle(Color.secondaryText)
                    .padding(.horizontal, 4)
            }
        }
    }

    // MARK: Shared rows / panels

    private func group<Content: View>(
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(spacing: 0) { content() }
            .padding(.horizontal, 18)
            .padding(.vertical, 3)
            .glowBareSwitches()
            .background {
                if Look.isGlow {
                    GlowRaised(radius: 30, depth: .card)
                } else {
                    RoundedRectangle(cornerRadius: 28, style: .continuous).fill(Color.card)
                }
            }
    }

    private var divider: some View {
        Rectangle()
            .fill(Color.hairline)
            .frame(height: Look.isGlow ? 1 : 0.5)
    }

    /// Icon, label (with an optional red value under it), control.
    private func row<Control: View>(
        icon: String?, label: String, value: String? = nil,
        @ViewBuilder control: () -> Control
    ) -> some View {
        HStack(spacing: 12) {
            if let icon {
                Image(systemName: icon)
                    .font(TypeScale.icon(20))
                    .foregroundStyle(Color.secondaryText)
                    .frame(width: 28)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(label)
                    .font(Self.text)
                    .foregroundStyle(Color.ink)
                if let value {
                    Text(value)
                        .font(Look.isGlow ? TypeScale.subhead : .system(size: 15))
                        .foregroundStyle(Self.red)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
            Spacer(minLength: 8)
            control()
        }
        .frame(minHeight: 58)
    }

    private func graphicalCalendar(selection: Binding<Date>) -> some View {
        DatePicker(
            "Date", selection: selection, displayedComponents: .date
        )
        .datePickerStyle(.graphical)
        .labelsHidden()
        .tint(Self.red)
        .padding(.vertical, 6)
    }

    private func timeWheel(selection: Binding<Date>) -> some View {
        DatePicker(
            "Time", selection: selection,
            displayedComponents: .hourAndMinute
        )
        .datePickerStyle(.wheel)
        .labelsHidden()
        .frame(height: 190)
        .clipped()
    }

    /// A date-only binding that keeps the time of day, so the
    /// Starts/Ends date pills never reset their time pills to
    /// midnight (and vice versa below).
    private func dateOnly(_ date: Binding<Date>) -> Binding<Date> {
        Binding(
            get: { date.wrappedValue },
            set: { newDay in
                let calendar = Calendar.current
                date.wrappedValue = calendar.date(
                    bySettingHour: calendar.component(
                        .hour, from: date.wrappedValue
                    ),
                    minute: calendar.component(
                        .minute, from: date.wrappedValue
                    ),
                    second: 0, of: newDay
                ) ?? newDay
            }
        )
    }

    private func timeOnly(_ date: Binding<Date>) -> Binding<Date> {
        Binding(
            get: { date.wrappedValue },
            set: { newTime in
                let calendar = Calendar.current
                date.wrappedValue = calendar.date(
                    bySettingHour: calendar.component(.hour, from: newTime),
                    minute: calendar.component(.minute, from: newTime),
                    second: 0, of: date.wrappedValue
                ) ?? newTime
            }
        )
    }

    private func toggle(_ target: Panel) {
        withAnimation(Motion.smooth(reduceMotion: reduceMotion)) {
            panel = panel == target ? nil : target
        }
    }

    // MARK: Saving

    private func save() {
        guard canSave else { return }
        if savedTaskID != nil {
            // The task is saved; only its repeat/block failed,
            // and that is already shown. Saving again would
            // duplicate it.
            dismiss()
            return
        }
        commitTag()
        isSaving = true
        saveProblem = nil
        let parsed = parsedTitle
        Task {
            switch kind {
            case .task: await saveTask(parsed)
            case .event: await saveEvent(parsed.title)
            }
            isSaving = false
        }
    }

    private func saveTask(_ parsed: (title: String, tags: [String])) async {
        let plannedDay = dateOn
            ? LocalDay(containing: day, in: .current) : nil
        let scheduledStart: Date? = if dateOn, timeOn {
            Calendar.current.date(
                bySettingHour: Calendar.current.component(.hour, from: time),
                minute: Calendar.current.component(.minute, from: time),
                second: 0, of: day
            )
        } else {
            nil
        }
        // Repeat starts where the task starts; a first occurrence
        // before today is refused before anything is saved.
        let repeatStart = scheduledStart
            ?? Self.at(hour: 9, on: dateOn ? day : Date())
        if repeatChoice != .never,
           LocalDay(containing: repeatStart, in: .current) < model.todayDay {
            saveProblem = "A repeating task cannot start before today. "
                + "Pick today or later, or set Repeat to Never."
            return
        }
        let defaultMinutes = AppSettings.defaultDurationMinutes
        guard let created = await model.addTask(
            title: parsed.title, notes: notes,
            projectID: selectedProjectID,
            categoryID: selectedProject?.categoryID,
            tags: tags + parsed.tags,
            plannedDay: plannedDay,
            scheduledStart: scheduledStart,
            durationMinutes: defaultMinutes > 0 ? defaultMinutes : 30
        ) else {
            // model.problem is shown by the feedback host.
            return
        }
        savedTaskID = created
        if model.problem != nil {
            // Saved, but its time could not be booked.
            saveProblem = model.problem
            model.problem = nil
            return
        }
        if repeatChoice != .never {
            var draft = RepetitionDraft()
            draft.start = repeatStart
            switch repeatChoice {
            case .never: break
            case .daily: draft.frequency = .daily
            case .weekdays:
                draft.frequency = .selectedWeekdays
                draft.weekdays = [.monday, .tuesday, .wednesday, .thursday, .friday]
            case .weekly: draft.frequency = .weekly
            case .monthly: draft.frequency = .monthly
            case .yearly: draft.frequency = .yearly
            }
            if let problem = await model.setTaskRepetition(
                created, draft: draft
            ) {
                saveProblem = "The task was saved, but its repetition "
                    + "could not be applied: \(problem) Long-press "
                    + "the task and choose Make Repeating to try again."
                return
            }
        }
        dismiss()
    }

    private func saveEvent(_ cleanTitle: String) async {
        let start: Date
        let end: Date
        if allDay {
            start = LocalDay(containing: eventStart, in: .current)
                .start(in: .current)
            end = LocalDay(containing: eventEnd, in: .current)
                .adding(days: 1).start(in: .current)
        } else {
            start = eventStart
            end = eventEnd
        }
        if let editing {
            if await model.updateEvent(
                editing, title: cleanTitle, projectID: selectedProjectID, start: start, end: end
            ) {
                dismiss()
            }
            return
        }
        if await model.addEvent(
            title: cleanTitle, projectID: selectedProjectID,
            start: start, end: end
        ) {
            dismiss()
        }
        // On failure model.problem is shown by the feedback host
        // and the sheet stays with everything typed.
    }
}
