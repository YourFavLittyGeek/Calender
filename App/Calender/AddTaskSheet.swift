import SwiftUI
import Domain
import Application

/// Quick capture, as a paper slip torn from a pad: the typed entry sits
/// on warm paper (dark paper in the dark theme) under a perforated edge,
/// every recognized part is stamped onto the slip, warnings print on it
/// before saving, and "will be saved as" reads like receipt lines with
/// dotted leaders. `#Project` and `@Area` file the task under real
/// records; an unknown name stays in the title and is never created
/// silently. Tapping a stamp's × puts its words back into the title.
/// Token buttons sit below the slip; Save is a black pill (white in the
/// dark), Cancel stays quiet.
struct AddTaskSheet: View {
    let plansToday: Bool
    var projectID: UUID?
    var categoryID: UUID?
    /// Pre-dated from Calendar's add-on-day; shows as a Planned pill and
    /// a day typed in the entry overrides it.
    var initialDay: LocalDay?

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var text = ""
    @State private var ignored: [String] = []
    @State private var isSaving = false
    @State private var confirmsDiscard = false
    /// Repetition chosen in capture, applied to the task once it
    /// is saved. Nil does not repeat.
    @State private var repetition: RepetitionDraft?
    @State private var showsRepetition = false
    /// Set once the task itself is saved, so a repetition failure
    /// can be shown without Save creating a second task.
    @State private var savedTaskID: UUID?
    @State private var saveProblem: String?
    /// Date chosen with the chips / picker below the slip. Until the
    /// user touches them, the opening context decides (today from
    /// Today, the tapped day from Calendar, none elsewhere); a date
    /// typed in the entry still wins over the chips.
    @State private var chosenDay: LocalDay?
    @State private var dateTouched = false
    @FocusState private var isFocused: Bool

    private var hasUnsavedText: Bool {
        savedTaskID == nil && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var effectiveDay: LocalDay? {
        if dateTouched { return chosenDay }
        return initialDay ?? (plansToday ? model.todayDay : nil)
    }

    var body: some View {
        let entry = model.understood(
            text, plannedToday: plansToday,
            projectID: projectID, categoryID: categoryID,
            plannedDay: effectiveDay, ignoring: ignored
        )
        let warnings = model.captureWarnings(for: entry)
        let canSave = !displayTitle(entry).isEmpty && !isSaving

        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.l) {
                    if Look.isGlow {
                        glowCapture(entry: entry, warnings: warnings)
                    } else {
                        slip(entry: entry, warnings: warnings)
                    }

                    // Pick the date with a tap — typing "tomorrow"
                    // still works and wins over these chips.
                    DayChoiceChips(
                        selection: Binding(
                            get: { effectiveDay },
                            set: { chosenDay = $0; dateTouched = true }
                        ),
                        today: model.todayDay
                    )
                    repetitionRow
                    if let saveProblem {
                        Label(saveProblem, systemImage: "exclamationmark.triangle.fill")
                            .font(TypeScale.subhead)
                            .foregroundStyle(Color.overdue)
                            .padding(.horizontal, 4)
                    }

                    if !model.categories.isEmpty || !model.projects.isEmpty {
                        ScrollView(.horizontal) {
                            HStack(spacing: 8) {
                                ForEach(model.categories) { category in
                                    tokenButton(
                                        "@\(category.name)",
                                        color: Color.text(hex: category.colorHex)
                                    )
                                }
                                ForEach(model.projects) { project in
                                    tokenButton(
                                        "#\(project.title)",
                                        color: Color.text(hex: project.colorHex)
                                    )
                                }
                            }
                            .padding(.vertical, 2)
                        }
                        .scrollIndicators(.hidden)
                    }

                    Text("Understood in English: days and times (“tomorrow at 3pm”), “by Friday” for a deadline, “for 30 min”, ! !! !!! for priority, #Project and @Area to file it.")
                        .font(TypeScale.caption)
                        .foregroundStyle(Color.secondaryText)
                        .padding(.horizontal, 4)
                }
                .padding(Spacing.xl)
                .padding(.bottom, Spacing.m)
            }
            .background(PageBackground())
            .navigationTitle(Look.isGlow ? "Quick task" : "Add Task")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        if hasUnsavedText { confirmsDiscard = true } else { dismiss() }
                    }
                        .foregroundStyle(Color.secondaryText)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        save(entry)
                    } label: {
                        if Look.isGlow {
                            Text("Save")
                                .font(TypeScale.bodySemibold)
                                .foregroundStyle(GlowColor.link)
                                .opacity(canSave ? 1 : 0.4)
                        } else {
                        Text("Save")
                            .font(TypeScale.subheadSemibold)
                            .foregroundStyle(colorScheme == .dark ? Color.black : Color.white)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 7)
                            .background(
                                colorScheme == .dark ? Color.white : Color.black,
                                in: Capsule()
                            )
                            .opacity(canSave ? 1 : 0.35)
                        }
                    }
                    .disabled(!canSave)
                }
            }
        }
        .onAppear { isFocused = true }
        .confirmationDialog(
            "Discard what you typed?", isPresented: $confirmsDiscard,
            titleVisibility: .visible
        ) {
            Button("Discard", role: .destructive) { dismiss() }
            Button("Keep Editing", role: .cancel) {}
        }
        // Swiping down or tapping outside would lose it without asking.
        .interactiveDismissDisabled(hasUnsavedText || isSaving)
        .feedbackHost()
        .sheet(isPresented: $showsRepetition) {
            RepetitionEditorSheet(
                target: .capture(initial: repetition) { repetition = $0 }
            )
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        }
    }

    /// Capture's way into the repetition editor: choose now, the
    /// rule is applied to the task when it is saved.
    private var repetitionRow: some View {
        HStack(spacing: 8) {
            Button {
                showsRepetition = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "repeat")
                        .font(TypeScale.icon(.row))
                    Text(repetition.map { "Repeats: \($0.summary)" }
                         ?? "Repeat…")
                        .font(TypeScale.subhead)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .foregroundStyle(Color.ink)
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .background(Look.isGlow ? Color.clear : Color.pill, in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("capture-repeat")
            .accessibilityLabel(
                repetition.map { "Repetition, \($0.summary). Tap to change." }
                    ?? "Make this task repeat"
            )
            if repetition != nil {
                Button {
                    repetition = nil
                } label: {
                    Image(systemName: "xmark.circle")
                        .font(TypeScale.icon(18))
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.secondaryText)
                .accessibilityLabel("Do not repeat")
            }
            Spacer(minLength: 0)
        }
    }

    // MARK: In the Glow design

    /// What is typed is sunken; what it means is a card of rows below it.
    private func glowCapture(entry: TypedEntry, warnings: [String]) -> some View {
        VStack(alignment: .leading, spacing: Spacing.l) {
            TextField("Call Mia tomorrow at 3pm", text: $text, axis: .vertical)
                .font(TypeScale.headlineRegular)
                .foregroundStyle(Color.ink)
                .focused($isFocused)
                .submitLabel(.done)
                .onSubmit { save(entry) }
                .accessibilityIdentifier("task-text")
                .frame(maxWidth: .infinity, minHeight: 76, alignment: .topLeading)
                .padding(.horizontal, 18)
                .padding(.vertical, 16)
                .background { GlowSunken(radius: 24) }
            ForEach(warnings, id: \.self) { warning in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(TypeScale.icon(15))
                        .accessibilityHidden(true)
                    Text(warning).font(TypeScale.subhead)
                }
                .foregroundStyle(Color.overdue)
                .padding(.horizontal, 6)
            }
            if !displayTitle(entry).isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    SectionHeader(title: "Will be saved as")
                    glowFacts(entry)
                }
                .transition(.opacity)
            }
        }
        .animation(Motion.smooth(reduceMotion: reduceMotion), value: warnings)
        .animation(Motion.smooth(reduceMotion: reduceMotion), value: entry.parts.count)
    }

    private func glowFacts(_ entry: TypedEntry) -> some View {
        GlowGroup {
            glowFact("Task", displayTitle(entry))
            ForEach(Array(entry.parts.enumerated()), id: \.offset) { _, part in
                glowFact(receiptLabel(for: part), style(for: part).text, isWarning: style(for: part).isWarning, words: words(of: part, in: entry))
            }
            if let minutes = defaultDurationMinutes(entry) {
                glowFact("Duration", "\(minutes) min, default")
            }
            if let repetition {
                glowFact("Repeats", repetition.summary)
            }
        }
    }

    private func words(of part: TypedEntry.Part, in entry: TypedEntry) -> String? {
        part.range.map { String(entry.text[$0]) }
    }

    /// With the words it came from, it can be taken back into the title.
    private func glowFact(_ name: String, _ value: String, isWarning: Bool = false, words: String? = nil) -> some View {
        HStack(spacing: Spacing.s) {
            Text(name)
                .font(TypeScale.body)
                .foregroundStyle(Color.ink)
                .fixedSize()
            Text(value)
                .font(TypeScale.callout)
                .monospacedDigit()
                .foregroundStyle(isWarning ? Color.overdue : Color.secondaryText)
                .multilineTextAlignment(.trailing)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .trailing)
            if let words {
                Button {
                    withAnimation(Motion.snappy(reduceMotion: reduceMotion)) { ignored.append(words) }
                } label: {
                    GlowIcon(.close, size: 18)
                        .foregroundStyle(Color.secondaryText)
                        .frame(width: 40, height: 44)
                }
                .buttonStyle(GlowFlatButtonStyle(radius: 14))
                .padding(.trailing, -10)
                .accessibilityLabel("Remove \(value), keep its words in the title")
            }
        }
        .frame(minHeight: 50)
    }

    // MARK: The slip

    /// The whole capture on one piece of paper: perforated top edge,
    /// typed entry, stamped parts, printed warnings, receipt lines.
    private func slip(entry: TypedEntry, warnings: [String]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            perforation

            Text("Quick capture")
                .font(TypeScale.micro)
                .tracking(1.4)
                .textCase(.uppercase)
                .foregroundStyle(Color.secondaryText)
                .padding(.horizontal, 20)

            VStack(alignment: .leading, spacing: 10) {
                TextField("Call Mia tomorrow at 3pm", text: $text, axis: .vertical)
                    .font(TypeScale.mono(16, weight: .medium))
                    .foregroundStyle(Color.ink)
                    .focused($isFocused)
                    .submitLabel(.done)
                    .onSubmit { save(entry) }
                    .accessibilityIdentifier("task-text")
                    .frame(minHeight: 56, alignment: .topLeading)
                DottedLeader(dash: [1.5, 3.5])
            }
            .padding(.horizontal, 20)

            if !entry.parts.isEmpty || defaultDurationMinutes(entry) != nil {
                ScrollView(.horizontal) {
                    HStack(spacing: 10) {
                        ForEach(Array(entry.parts.enumerated()), id: \.offset) { index, part in
                            pill(for: part, in: entry, index: index)
                                .transition(
                                    .scale(scale: 0.7).combined(with: .opacity)
                                )
                        }
                        if let minutes = defaultDurationMinutes(entry) {
                            defaultDurationPill(minutes)
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 8)
                }
                .scrollIndicators(.hidden)
                .animation(Motion.snappy(reduceMotion: reduceMotion), value: entry.parts.count)
            }

            ForEach(warnings, id: \.self) { warning in
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(TypeScale.icon(.row))
                        .foregroundStyle(Color.overdue)
                    Text(warning).font(TypeScale.mono(15)).foregroundStyle(Color.ink)
                    Spacer(minLength: 0)
                }
                .padding(14)
                .background(
                    Color.overdue.opacity(0.06),
                    in: RoundedRectangle(cornerRadius: Radius.tile, style: .continuous)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: Radius.tile, style: .continuous)
                        .strokeBorder(
                            Color.overdue.opacity(0.55),
                            style: StrokeStyle(lineWidth: 1, dash: [5, 4])
                        )
                }
                .padding(.horizontal, 20)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
            .animation(Motion.smooth(reduceMotion: reduceMotion), value: warnings)

            if !displayTitle(entry).isEmpty {
                receipt(entry)
                    .padding(.horizontal, 20)
            }
        }
        .padding(.bottom, 20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(LinearGradient(
                    colors: [Color.paperTop, Color.paperBottom],
                    startPoint: .top, endPoint: .bottom
                ))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.paperBorder, lineWidth: 1)
        }
        .tokenShadow(.card)
    }

    /// The torn edge: a dashed perforation line with a semicircle notch
    /// punched out of each side of the slip. The notches are page-colored
    /// circles centered on the slip's edges, so they read as holes.
    private var perforation: some View {
        ZStack {
            DottedLeader(dash: [6, 5])
                .padding(.horizontal, 16)
            HStack {
                Circle()
                    .fill(Color.page)
                    .frame(width: 18, height: 18)
                    .offset(x: -9)
                Spacer()
                Circle()
                    .fill(Color.page)
                    .frame(width: 18, height: 18)
                    .offset(x: 9)
            }
        }
        .frame(height: 26)
        .accessibilityHidden(true)
    }

    /// "Will be saved as", printed like a receipt: one line per fact,
    /// label and value joined by a dotted leader.
    private func receipt(_ entry: TypedEntry) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            DottedLeader(dash: [6, 5])
            Text("Will be saved as")
                .font(TypeScale.micro)
                .tracking(1.4)
                .textCase(.uppercase)
                .foregroundStyle(Color.secondaryText)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 2)

            receiptRow(label: "Task", value: displayTitle(entry), emphasized: true)
            ForEach(Array(entry.parts.enumerated()), id: \.offset) { _, part in
                receiptRow(label: receiptLabel(for: part), value: style(for: part).text)
            }
            if let minutes = defaultDurationMinutes(entry) {
                receiptRow(label: "Duration", value: "\(minutes) min · default")
            }
            if let repetition {
                receiptRow(label: "Repeats", value: repetition.summary)
            }
        }
    }

    private func receiptRow(label: String, value: String, emphasized: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label)
                .font(TypeScale.captionSemibold)
                .tracking(0.8)
                .textCase(.uppercase)
                .foregroundStyle(Color.secondaryText)
                .lineLimit(1)
            DottedLeader(dash: [1.5, 3.5])
                .layoutPriority(-1)
            Text(value)
                .font(TypeScale.mono(15, weight: emphasized ? .semibold : .regular))
                .monospacedDigit()
                .foregroundStyle(Color.ink)
                .multilineTextAlignment(.trailing)
                .contentTransition(.opacity)
        }
    }

    private func receiptLabel(for part: TypedEntry.Part) -> String {
        switch part.value {
        case .when: "When"
        case .duration: "Duration"
        case .priority: "Priority"
        case .project: "Project"
        case .category: "Area"
        case .tag: "Tag"
        }
    }

    /// The title as it will actually be saved: unknown `#`/`@` names are
    /// part of it, known ones are not.
    private func displayTitle(_ entry: TypedEntry) -> String {
        var entry = entry
        for index in entry.parts.indices.reversed() {
            switch entry.parts[index].value {
            case .project(.unknown), .category(.unknown): entry.remove(index)
            default: break
            }
        }
        return entry.title
    }

    /// Settings → Default task duration, when it will apply: a duration
    /// typed in the entry always wins. Shown as its own stamp because it
    /// is not something the user typed, and it has no × — typing a
    /// duration, or changing the setting, is how it goes away.
    private func defaultDurationMinutes(_ entry: TypedEntry) -> Int? {
        let minutes = AppSettings.defaultDurationMinutes
        guard minutes > 0 else { return nil }
        let hasDuration = entry.parts.contains {
            if case .duration = $0.value { true } else { false }
        }
        return hasDuration ? nil : minutes
    }

    private func defaultDurationPill(_ minutes: Int) -> some View {
        stamp(
            text: "\(minutes) min · default", symbol: "clock",
            color: Color.secondaryText, isWarning: false, rotation: -0.8
        )
        .accessibilityLabel(
            "Default duration \(minutes) minutes, from Settings. Type a duration to override it."
        )
    }

    // MARK: Stamped parts

    private struct PillStyle {
        let text: String
        let symbol: String
        let color: Color
        let isWarning: Bool
    }

    /// A recognized part as a rubber stamp on the slip: bordered,
    /// uppercase, slightly rotated, alternating the tilt by position so
    /// no two stamps land quite alike. The × keeps its 28pt target and
    /// the whole stamp keeps a 44pt-tall touch area.
    private func pill(for part: TypedEntry.Part, in entry: TypedEntry, index: Int) -> some View {
        let style = style(for: part)
        return HStack(spacing: 6) {
            Image(systemName: style.symbol)
                .font(TypeScale.microBold)
            Text(style.text)
                .font(TypeScale.captionSemibold)
                .tracking(0.8)
                .textCase(.uppercase)
                .lineLimit(1)
            if let range = part.range {
                Button {
                    let words = String(entry.text[range])
                    withAnimation(Motion.snappy(reduceMotion: reduceMotion)) {
                        ignored.append(words)
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(TypeScale.microBold)
                        .frame(minWidth: 28, minHeight: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove \(style.text), keep its words in the title")
            }
        }
        .foregroundStyle(style.color)
        .padding(.leading, 10)
        .padding(.trailing, part.range == nil ? 10 : 2)
        .frame(minHeight: 34)
        .background(
            style.color.opacity(0.07),
            in: RoundedRectangle(cornerRadius: 5, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .strokeBorder(
                    style.color.opacity(style.isWarning ? 0.85 : 0.65),
                    lineWidth: 1.5
                )
        }
        .overlay {
            RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                .strokeBorder(style.color.opacity(0.30), lineWidth: 0.7)
                .padding(2.5)
        }
        .rotationEffect(.degrees(index.isMultiple(of: 2) ? -1.1 : 0.9))
        .frame(minHeight: 44)
    }

    /// The same stamp without a ×, for facts nobody typed.
    private func stamp(
        text: String, symbol: String, color: Color,
        isWarning: Bool, rotation: Double
    ) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .font(TypeScale.microBold)
            Text(text)
                .font(TypeScale.captionSemibold)
                .tracking(0.8)
                .textCase(.uppercase)
                .lineLimit(1)
        }
        .foregroundStyle(color)
        .padding(.horizontal, 10)
        .frame(minHeight: 34)
        .background(
            color.opacity(0.07),
            in: RoundedRectangle(cornerRadius: 5, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .strokeBorder(
                    color.opacity(isWarning ? 0.85 : 0.65),
                    lineWidth: 1.5
                )
        }
        .overlay {
            RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                .strokeBorder(color.opacity(0.30), lineWidth: 0.7)
                .padding(2.5)
        }
        .rotationEffect(.degrees(rotation))
        .frame(minHeight: 44)
    }

    private func style(for part: TypedEntry.Part) -> PillStyle {
        switch part.value {
        case .when(let when):
            let name = switch when.meaning {
            case .plannedDay: "Planned"
            case .scheduled: "Scheduled"
            case .deadline: "Due"
            }
            var text = "\(name) \(when.day.shortText)"
            if let time = when.time,
               let date = try? LocalDateTime(day: when.day, hour: time.hour, minute: time.minute)
                   .date(in: .current) {
                text += " \(date.timeText)"
            }
            return PillStyle(text: text, symbol: "calendar", color: Color.ink, isWarning: false)
        case .duration(let seconds):
            return PillStyle(
                text: durationText(seconds), symbol: "clock",
                color: Color.ink, isWarning: false
            )
        case .priority(let priority):
            return PillStyle(
                text: "\(priority.label) priority", symbol: "exclamationmark",
                color: priority == .urgent ? Color.overdue : Color.ink,
                isWarning: false
            )
        case .project(.known(let id)):
            let project = model.project(id)
            return PillStyle(
                text: "#\(project?.title ?? "Project")", symbol: Glyph.project,
                color: project.map { Color.text(hex: $0.colorHex) } ?? Color.ink,
                isWarning: false
            )
        case .project(.unknown(let name)):
            return PillStyle(
                text: "#\(name)?", symbol: "folder.badge.questionmark",
                color: Color.overdue, isWarning: true
            )
        case .category(.known(let id)):
            let category = model.category(id)
            // An area nobody typed and the sheet was not opened with came
            // from Settings → Default area; say so on the pill.
            let isDefault = part.range == nil && categoryID == nil
                && id == AppSettings.defaultAreaID
            return PillStyle(
                text: "@\(category?.name ?? "Area")\(isDefault ? " · default" : "")", symbol: Glyph.area,
                color: category.map { Color.text(hex: $0.colorHex) } ?? Color.ink,
                isWarning: false
            )
        case .category(.unknown(let name)):
            return PillStyle(
                text: "@\(name)?", symbol: Glyph.area,
                color: Color.overdue, isWarning: true
            )
        case .tag(let tag):
            return PillStyle(
                text: "+\(tag)", symbol: Glyph.tag,
                color: Color.ink, isWarning: false
            )
        }
    }

    /// Appends a real `@Area` or `#Project` token, as the mockup's token
    /// buttons did for its three demo areas. Below the slip, dashed like
    /// a coupon edge.
    private func tokenButton(_ token: String, color: Color) -> some View {
        Button {
            withAnimation(Motion.snappy(reduceMotion: reduceMotion)) {
                text = text.isEmpty || text.hasSuffix(" ") ? text + token : text + " " + token
            }
            isFocused = true
        } label: {
            Text(token)
                .font(Look.isGlow ? TypeScale.callout : TypeScale.mono(14, weight: .medium))
                .foregroundStyle(color)
                .padding(.horizontal, 12)
                .frame(minHeight: 38)
                .background(Look.isGlow ? Color.clear : Color.pill, in: Capsule())
                .overlay {
                    if !Look.isGlow {
                        Capsule().strokeBorder(
                            color.opacity(0.45),
                            style: StrokeStyle(lineWidth: 1, dash: [4, 3])
                        )
                    }
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Add \(token)")
    }

    private func save(_ entry: TypedEntry) {
        guard !displayTitle(entry).isEmpty, !isSaving else { return }
        if savedTaskID != nil {
            // The task is saved; only its repetition failed, and
            // that is already shown. Saving again would duplicate it.
            dismiss()
            return
        }
        isSaving = true
        Task {
            // If it fails, the sheet stays with its text, and says why.
            guard let created = await model.add(entry) else {
                isSaving = false
                return
            }
            savedTaskID = created
            if let repetition {
                if let problem = await model.setTaskRepetition(
                    created, draft: repetition
                ) {
                    saveProblem = "The task was saved, but its repetition "
                        + "could not be applied: \(problem) Long-press "
                        + "the task and choose Make Repeating to try again."
                    isSaving = false
                    return
                }
            }
            isSaving = false
            dismiss()
        }
    }
}


/// One-tap date choice: Today / Tomorrow / No date, plus a calendar
/// picker for any other day, so choosing a date in quick capture
/// never requires typing it.
struct DayChoiceChips: View {
    @Binding var selection: LocalDay?
    let today: LocalDay
    @State private var showsPicker = false
    @State private var pickerDate = Date()

    private var tomorrow: LocalDay { today.adding(days: 1) }
    private var isCustom: Bool {
        guard let selection else { return false }
        return selection != today && selection != tomorrow
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                chip("Today", selected: selection == today) { selection = today }
                chip("Tomorrow", selected: selection == tomorrow) { selection = tomorrow }
                chip("No date", selected: selection == nil) { selection = nil }
                chip(
                    isCustom ? selection!.shortText : "Pick…",
                    symbol: "calendar",
                    selected: isCustom
                ) {
                    pickerDate = (selection ?? today).start(in: .current)
                    showsPicker.toggle()
                }
                Spacer(minLength: 0)
            }
            if showsPicker {
                DatePicker(
                    "Date",
                    selection: Binding(
                        get: { pickerDate },
                        set: {
                            pickerDate = $0
                            selection = LocalDay(containing: $0, in: .current)
                        }
                    ),
                    displayedComponents: .date
                )
                .datePickerStyle(.graphical)
                .tint(Color.controlTint)
                .accessibilityIdentifier("day-choice-picker")
            }
        }
    }

    private func chip(
        _ title: String, symbol: String? = nil,
        selected: Bool, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(TypeScale.icon(14))
                }
                Text(title)
                    .font(Look.isGlow ? TypeScale.subheadSemibold : TypeScale.subhead.weight(selected ? .semibold : .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(Look.isGlow ? (selected ? Color.ink : Color.secondaryText) : selected ? Color.page : Color.ink)
            .padding(.horizontal, 13)
            .frame(minHeight: 38)
            .background {
                if Look.isGlow {
                    GlowBuried(radius: 15).opacity(selected ? 1 : 0)
                } else {
                    Capsule().fill(selected ? Color.ink : Color.pill)
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }
}

/// A horizontal dotted/dashed rule that stretches to fill its row: the
/// perforation across the slip's top, the line under the typed entry,
/// and the leaders joining receipt labels to their values.
struct DottedLeader: View {
    var dash: [CGFloat] = [1.5, 3.5]

    var body: some View {
        GeometryReader { geometry in
            Path { path in
                path.move(to: CGPoint(x: 0, y: 0.5))
                path.addLine(to: CGPoint(x: geometry.size.width, y: 0.5))
            }
            .stroke(
                Color.secondaryText.opacity(0.45),
                style: StrokeStyle(lineWidth: 1, dash: dash)
            )
        }
        .frame(height: 1)
        .accessibilityHidden(true)
    }
}
