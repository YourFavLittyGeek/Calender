import SwiftUI
import Domain
import Application

/// Quick capture. Typed text is understood live: every recognized part
/// pops in as a pill, warnings appear before saving, and what will be
/// saved is shown first. `#Project` and `@Area` file the task under real
/// records; an unknown name stays in the title and is never created
/// silently. Tapping a pill's × puts its words back into the title.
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
    @State private var text = ""
    @State private var ignored: [String] = []
    @State private var isSaving = false
    @FocusState private var isFocused: Bool

    var body: some View {
        let entry = model.understood(
            text, plannedToday: plansToday,
            projectID: projectID, categoryID: categoryID,
            plannedDay: initialDay, ignoring: ignored
        )
        let warnings = model.captureWarnings(for: entry)

        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    TextField("Call Mia tomorrow at 3pm", text: $text, axis: .vertical)
                        .font(.title3.weight(.medium))
                        .focused($isFocused)
                        .submitLabel(.done)
                        .onSubmit { save(entry) }
                        .accessibilityIdentifier("task-text")
                        .padding(16)
                        .cardSurface(radius: 20)

                    if !entry.parts.isEmpty || defaultDurationMinutes(entry) != nil {
                        ScrollView(.horizontal) {
                            HStack(spacing: 8) {
                                ForEach(Array(entry.parts.enumerated()), id: \.offset) { _, part in
                                    pill(for: part, in: entry)
                                        .transition(
                                            .scale(scale: 0.7).combined(with: .opacity)
                                        )
                                }
                                if let minutes = defaultDurationMinutes(entry) {
                                    defaultDurationPill(minutes)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                        .scrollIndicators(.hidden)
                        .animation(Motion.snappy(reduceMotion: reduceMotion), value: entry.parts.count)
                    }

                    ForEach(warnings, id: \.self) { warning in
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(Color.overdue)
                            Text(warning).font(.subheadline)
                            Spacer(minLength: 0)
                        }
                        .padding(14)
                        .background(Color.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(Color.overdue.opacity(0.45), lineWidth: 1)
                        }
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                    .animation(Motion.smooth(reduceMotion: reduceMotion), value: warnings)

                    if !displayTitle(entry).isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            SectionHeader(title: "Will be saved as")
                            Text(displayTitle(entry))
                                .font(.body.weight(.medium))
                                .contentTransition(.opacity)
                        }
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .cardSurface(radius: 20)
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
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(20)
                .padding(.bottom, 12)
            }
            .background(Color.page.ignoresSafeArea())
            .navigationTitle("Add Task")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save(entry) }
                        .disabled(displayTitle(entry).isEmpty || isSaving)
                }
            }
        }
        .onAppear { isFocused = true }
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
    /// typed in the entry always wins. Shown as its own pill because it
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
        HStack(spacing: 6) {
            Image(systemName: "clock")
                .font(.caption.weight(.semibold))
            Text("\(minutes) min · default")
                .font(.subheadline.weight(.medium))
                .lineLimit(1)
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .frame(minHeight: 38)
        .background(Color.pill, in: Capsule())
        .overlay { Capsule().strokeBorder(Color.hairline, lineWidth: 1) }
        .frame(minHeight: 44)
        .accessibilityLabel(
            "Default duration \(minutes) minutes, from Settings. Type a duration to override it."
        )
    }

    // MARK: Parsed pills

    private struct PillStyle {
        let text: String
        let symbol: String
        let color: Color
        let isWarning: Bool
    }

    private func pill(for part: TypedEntry.Part, in entry: TypedEntry) -> some View {
        let style = style(for: part)
        return HStack(spacing: 6) {
            Image(systemName: style.symbol)
                .font(.caption.weight(.semibold))
            Text(style.text)
                .font(.subheadline.weight(.medium))
                .lineLimit(1)
            if let range = part.range {
                Button {
                    let words = String(entry.text[range])
                    withAnimation(Motion.snappy(reduceMotion: reduceMotion)) {
                        ignored.append(words)
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption2.weight(.bold))
                        .frame(minWidth: 28, minHeight: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove \(style.text), keep its words in the title")
            }
        }
        .foregroundStyle(style.color)
        .padding(.leading, 12)
        .padding(.trailing, part.range == nil ? 12 : 4)
        .frame(minHeight: 38)
        .background(Color.pill, in: Capsule())
        .overlay {
            if style.isWarning {
                Capsule().strokeBorder(Color.overdue.opacity(0.55), lineWidth: 1)
            }
        }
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
            return PillStyle(text: text, symbol: "calendar", color: .primary, isWarning: false)
        case .duration(let seconds):
            return PillStyle(
                text: durationText(seconds), symbol: "clock",
                color: .primary, isWarning: false
            )
        case .priority(let priority):
            return PillStyle(
                text: "\(priority.label) priority", symbol: "exclamationmark",
                color: priority == .urgent ? Color.overdue : .primary,
                isWarning: false
            )
        case .project(.known(let id)):
            let project = model.project(id)
            return PillStyle(
                text: "#\(project?.title ?? "Project")", symbol: "folder",
                color: project.map { Color.text(hex: $0.colorHex) } ?? .primary,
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
                text: "@\(category?.name ?? "Area")\(isDefault ? " · default" : "")", symbol: "tag",
                color: category.map { Color.text(hex: $0.colorHex) } ?? .primary,
                isWarning: false
            )
        case .category(.unknown(let name)):
            return PillStyle(
                text: "@\(name)?", symbol: "tag.slash",
                color: Color.overdue, isWarning: true
            )
        }
    }

    /// Appends a real `@Area` or `#Project` token, as the mockup's token
    /// buttons did for its three demo areas.
    private func tokenButton(_ token: String, color: Color) -> some View {
        Button {
            withAnimation(Motion.snappy(reduceMotion: reduceMotion)) {
                text = text.isEmpty || text.hasSuffix(" ") ? text + token : text + " " + token
            }
            isFocused = true
        } label: {
            Text(token)
                .font(.subheadline.monospaced().weight(.medium))
                .foregroundStyle(color)
                .padding(.horizontal, 12)
                .frame(minHeight: 38)
                .background(Color.pill, in: Capsule())
                .overlay { Capsule().strokeBorder(Color.hairline, lineWidth: 1) }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Add \(token)")
    }

    private func save(_ entry: TypedEntry) {
        guard !displayTitle(entry).isEmpty, !isSaving else { return }
        isSaving = true
        Task {
            // If it fails, the sheet closes so that the message can appear, and nothing was saved.
            _ = await model.add(entry)
            dismiss()
        }
    }
}
