import SwiftUI
import Domain
import Application

// MARK: - Empty state

/// The designed empty state, shared by Today and the surfaces below:
/// a light-outline icon in a hairline ring, a Didot headline, a quiet
/// subtitle, and at most one action. No mock content ever stands in
/// for the missing data; the subtitle says what is actually true.
struct EmptyStateView: View {
    let systemImage: String
    let headline: String
    let subtitle: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(TypeScale.icon(30))
                .foregroundStyle(Color.secondaryText)
                .frame(width: 76, height: 76)
                .overlay {
                    Circle().strokeBorder(Color.hairlineStrong, lineWidth: 1)
                }
                .accessibilityHidden(true)
            Text(headline)
                .font(TypeScale.display(28))
                .foregroundStyle(Color.ink)
                .multilineTextAlignment(.center)
            Text(subtitle)
                .font(TypeScale.body)
                .foregroundStyle(Color.secondaryText)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 320)
            if let actionTitle, let action {
                Button(action: action) {
                    Text(actionTitle)
                        .font(TypeScale.bodySemibold)
                        .foregroundStyle(Color.page)
                        .padding(.horizontal, Spacing.xl)
                        .frame(minHeight: 44)
                        .background(Color.ink, in: Capsule())
                }
                .buttonStyle(.plain)
                .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, Spacing.xxl)
        .padding(.vertical, 36)
    }
}

// MARK: - Surfaces

/// The four places that are not rooms. Reached from the one menu button in
/// `RootView`; each is a sheet over whichever room is showing.
enum Surface: String, CaseIterable, Identifiable {
    case search = "Search"
    case inbox = "Inbox"
    case archive = "Archive"
    case trash = "Trash"

    var id: Self { self }
    var symbol: String {
        switch self {
        case .search: "magnifyingglass"
        case .inbox: "tray"
        case .archive: "archivebox"
        case .trash: "trash"
        }
    }
}

/// Open tasks that are filed nowhere and dated nowhere: the core's
/// inbox definition (`PlanningLists.inbox`) rebuilt from what
/// `AppModel` already loads, because the model does not expose the
/// core list itself. One approximation: work blocks are only loaded
/// for about a year either side of today, so a block outside that
/// window would not keep its task out of the Inbox here.
@MainActor
func inboxRows(_ model: AppModel) -> [TaskRow] {
    let blocked = Set(model.workBlocks.compactMap(\.taskID))
    return model.openTasks.filter { row in
        let task = row.task
        return task.parentTaskID == nil && task.projectID == nil
            && task.categoryID == nil && task.deadline == nil
            && task.plannedDay == nil && !blocked.contains(task.id)
            && !(task.schedule?.repeats(onOrAfter: model.todayDay) ?? false)
    }
    .sorted {
        ($0.task.createdAt, $0.task.sortOrder) > ($1.task.createdAt, $1.task.sortOrder)
    }
}

/// One surface as a sheet. Rows are deliberately simple — title, area
/// dot, date — with no swipe actions. Selecting an open task or an
/// area goes to Areas filtered to that area (where open tasks are
/// listed); a current project opens its real detail sheet. There is
/// no task detail screen to open, so completed tasks are shown but
/// not selectable. Archive and Trash rows carry the one action that
/// belongs there: Unarchive, or Restore.
struct SurfaceSheet: View {
    let surface: Surface
    /// Go to Areas, filtered to this area (nil clears the filter).
    var onSelectArea: (UUID?) -> Void = { _ in }
    /// Dismiss, then open quick capture.
    var onAddTask: () -> Void = {}
    /// Dismiss, then open Settings.
    var onOpenSettings: () -> Void = {}

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    /// The one tag Search is filtered to, canonical, or nil for all.
    @State private var selectedTag: String?
    @State private var selectedProject: Project?
    /// Rows with an unarchive/restore in flight, so a second tap
    /// cannot act on a row that is already leaving.
    @State private var busy: Set<UUID> = []
    /// A problem from an Archive/Trash action, shown in this sheet
    /// (the rooms' own alert is underneath it).
    @State private var surfaceProblem: String?
    /// A Trash entry whose project or parent is in Trash too: the
    /// core changed nothing and is waiting for the choice below.
    @State private var pendingRestore: TrashEntry?

    var body: some View {
        NavigationStack {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.page.ignoresSafeArea())
                .navigationTitle(surface.rawValue)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
        }
        .sheet(item: $selectedProject) { project in
            ProjectDetailView(projectID: project.id)
                .presentationDragIndicator(.visible)
        }
        // Focus opens over the rooms, so make way for it.
        .onChange(of: model.focusSession?.id) { _, started in
            if started != nil { dismiss() }
        }
        .alert(
            "Problem",
            isPresented: Binding(
                get: { surfaceProblem != nil },
                set: { if !$0 { surfaceProblem = nil } }
            )
        ) {
            Button("OK") { surfaceProblem = nil }
        } message: {
            Text(surfaceProblem ?? "")
        }
        .confirmationDialog(
            "Restore this?",
            isPresented: Binding(
                get: { pendingRestore != nil },
                set: { if !$0 { pendingRestore = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Restore with its project or parent") {
                if let entry = pendingRestore {
                    pendingRestore = nil
                    restore(entry, place: .withContainers)
                }
            }
            Button("Restore on its own") {
                if let entry = pendingRestore {
                    pendingRestore = nil
                    restore(entry, place: .inbox)
                }
            }
            Button("Cancel", role: .cancel) { pendingRestore = nil }
        } message: {
            Text("What it belongs to is in Trash too. Restore that as well, "
                + "with everything deleted with it, or restore this on its "
                + "own, outside it. Nothing has been restored yet.")
        }
        .presentationDragIndicator(.visible)
    }

    @ViewBuilder
    private var content: some View {
        switch surface {
        case .search: searchContent
        case .inbox: inboxContent
        case .archive: archiveContent
        case .trash: trashContent
        }
    }

    // MARK: Search

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The query without a leading `+`, for matching tags as typed.
    private var tagNeedle: String {
        trimmedQuery.hasPrefix("+") ? String(trimmedQuery.dropFirst()) : trimmedQuery
    }

    private func matchesQuery(title: String, notes: String, tags: [String] = []) -> Bool {
        trimmedQuery.isEmpty
            || title.localizedCaseInsensitiveContains(trimmedQuery)
            || notes.localizedCaseInsensitiveContains(trimmedQuery)
            || (!tagNeedle.isEmpty && tags.contains { $0.localizedCaseInsensitiveContains(tagNeedle) })
    }

    private var matchingTasks: [TaskRow] {
        guard !trimmedQuery.isEmpty || selectedTag != nil else { return [] }
        return model.allTasks
            .filter { row in
                matchesQuery(title: row.task.title, notes: row.task.notes, tags: row.task.tags)
                    && (selectedTag == nil || row.task.tags.contains(selectedTag!))
            }
            .sorted {
                if $0.task.isCompleted != $1.task.isCompleted {
                    return !$0.task.isCompleted
                }
                return $0.task.title < $1.task.title
            }
    }

    private var matchingProjects: [Project] {
        guard !trimmedQuery.isEmpty, selectedTag == nil else { return [] }
        return model.projects.filter {
            $0.title.localizedCaseInsensitiveContains(trimmedQuery)
                || $0.summary.localizedCaseInsensitiveContains(trimmedQuery)
        }
    }

    private var matchingAreas: [Domain.Category] {
        guard !trimmedQuery.isEmpty, selectedTag == nil else { return [] }
        return model.categories.filter {
            $0.name.localizedCaseInsensitiveContains(trimmedQuery)
        }
    }

    private var matchingArchivedTasks: [TaskItem] {
        guard !trimmedQuery.isEmpty || selectedTag != nil else { return [] }
        return model.archivedTasks.filter { task in
            matchesQuery(title: task.title, notes: task.notes, tags: task.tags)
                && (selectedTag == nil || task.tags.contains(selectedTag!))
        }
    }

    private var matchingArchivedProjects: [Project] {
        guard !trimmedQuery.isEmpty, selectedTag == nil else { return [] }
        return model.archivedProjects.filter {
            $0.title.localizedCaseInsensitiveContains(trimmedQuery)
                || $0.summary.localizedCaseInsensitiveContains(trimmedQuery)
        }
    }

    /// Search covers what the model loads: current tasks (completed
    /// included), projects, areas, and archived tasks and projects.
    /// Trashed items are loaded for the Trash surface but are not
    /// searched; the empty state says so instead of implying nothing
    /// exists.
    /// One chip per tag in use, plus All. Tapping the chosen tag again
    /// clears it. Hidden entirely when no task is tagged.
    @ViewBuilder
    private var tagFilterRow: some View {
        if !model.allTags.isEmpty {
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    tagChip(nil, label: "All")
                    ForEach(model.allTags, id: \.self) { tag in
                        tagChip(tag, label: "+\(tag)")
                    }
                }
                .padding(.horizontal, Spacing.screenInset)
                .padding(.vertical, 8)
            }
            .scrollIndicators(.hidden)
        }
    }

    private func tagChip(_ tag: String?, label: String) -> some View {
        let isSelected = selectedTag == tag
        return Button {
            selectedTag = isSelected && tag != nil ? nil : tag
        } label: {
            Text(label)
                .font(TypeScale.captionSemibold)
                .foregroundStyle(isSelected ? Color.page : Color.ink)
                .padding(.horizontal, 12)
                .frame(minHeight: 32)
                .background(isSelected ? Color.ink : Color.card, in: Capsule())
                .overlay {
                    Capsule().strokeBorder(Color.hairline, lineWidth: 1)
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .frame(minHeight: 44)
        .accessibilityIdentifier(tag.map { "search-tag-\($0)" } ?? "search-tag-all")
        .accessibilityLabel(tag.map { "Filter to tasks tagged \($0)" } ?? "Show tasks with any tag")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private var searchContent: some View {
        VStack(spacing: 0) {
            tagFilterRow
            searchResults
        }
        .searchable(text: $query, prompt: "Tasks, projects, areas, +tags")
        .autocorrectionDisabled()
    }

    @ViewBuilder
    private var searchResults: some View {
        Group {
            if trimmedQuery.isEmpty && selectedTag == nil {
                EmptyStateView(
                    systemImage: Surface.search.symbol,
                    headline: "Search everything",
                    subtitle: "Tasks, projects and areas, by title, notes or "
                        + "+tag, including the archive. Deleted items are not "
                        + "searched; they are in Trash."
                )
            } else if matchingTasks.isEmpty && matchingProjects.isEmpty
                && matchingAreas.isEmpty && matchingArchivedTasks.isEmpty
                && matchingArchivedProjects.isEmpty {
                EmptyStateView(
                    systemImage: Surface.search.symbol,
                    headline: "Nothing found",
                    subtitle: "No task, project or area matches “\(trimmedQuery)”, "
                        + "in your rooms or the archive. Deleted items are "
                        + "not searched; they are in Trash."
                )
            } else {
                List {
                    if !matchingAreas.isEmpty {
                        Section("Areas") {
                            ForEach(matchingAreas) { area in
                                Button {
                                    onSelectArea(area.id)
                                } label: {
                                    simpleRow(
                                        title: area.name,
                                        dotHex: area.colorHex,
                                        detail: "Area"
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    if !matchingProjects.isEmpty {
                        Section("Projects") {
                            ForEach(matchingProjects) { project in
                                Button {
                                    selectedProject = project
                                } label: {
                                    simpleRow(
                                        title: project.title,
                                        dotHex: project.colorHex,
                                        detail: project.status == .completed
                                            ? "Project · Completed" : "Project"
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    if !matchingTasks.isEmpty {
                        Section("Tasks") {
                            ForEach(Array(matchingTasks.prefix(50))) { row in
                                taskRow(row)
                            }
                            if matchingTasks.count > 50 {
                                Text("Showing the first 50 of \(matchingTasks.count). Keep typing to narrow it down.")
                                    .font(TypeScale.caption)
                                    .foregroundStyle(Color.secondaryText)
                            }
                        }
                    }
                    if !matchingArchivedProjects.isEmpty
                        || !matchingArchivedTasks.isEmpty {
                        // Shown, not selectable: bringing one back is
                        // the Archive surface's job, and a project
                        // detail sheet only knows current projects.
                        Section("Archived") {
                            ForEach(matchingArchivedProjects) { project in
                                simpleRow(
                                    title: project.title,
                                    dotHex: project.colorHex,
                                    detail: "Project · Archived"
                                )
                                .opacity(0.65)
                            }
                            ForEach(matchingArchivedTasks) { task in
                                simpleRow(
                                    title: task.title,
                                    dotHex: areaColorHex(for: task),
                                    detail: "Task · Archived"
                                )
                                .opacity(0.65)
                            }
                        }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
    }

    // MARK: Inbox

    @ViewBuilder
    private var inboxContent: some View {
        let rows = inboxRows(model)
        if rows.isEmpty {
            EmptyStateView(
                systemImage: Surface.inbox.symbol,
                headline: "Inbox zero",
                subtitle: "Open tasks with no area, project or date land here "
                    + "until you file them. There are none right now.",
                actionTitle: "Add a task",
                action: onAddTask
            )
        } else {
            List {
                Section {
                    ForEach(rows) { row in
                        taskRow(row)
                    }
                } header: {
                    Text("\(rows.count) unfiled")
                } footer: {
                    Text("No area, project or date yet. Open one in Areas to file it, "
                        + "or give it a date from Today.")
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
        }
    }

    // MARK: Archive

    /// What was actually archived — tasks and projects, each with its
    /// Unarchive button — and, below, completed work still in the
    /// rooms. Unarchiving a task brings its archived subtasks back
    /// with it and leaves it completed; unarchiving a project leaves
    /// its status as it was. Neither needs a confirmation: both are
    /// reversible from the rooms.
    @ViewBuilder
    private var archiveContent: some View {
        let doneTasks = model.allTasks
            .filter(\.task.isCompleted)
            .sorted {
                ($0.task.completedAt ?? .distantPast)
                    > ($1.task.completedAt ?? .distantPast)
            }
        let doneProjects = model.projects.filter { $0.status == .completed }
        if model.archivedTasks.isEmpty && model.archivedProjects.isEmpty
            && doneTasks.isEmpty && doneProjects.isEmpty {
            EmptyStateView(
                systemImage: Surface.archive.symbol,
                headline: "Nothing put away",
                subtitle: "Archived tasks and projects land here, and can "
                    + "be brought back. Completed work still in your rooms "
                    + "is listed here too. There is none of either yet."
            )
        } else {
            List {
                if !model.archivedProjects.isEmpty {
                    Section("Archived projects") {
                        ForEach(model.archivedProjects) { project in
                            actionRow(
                                title: project.title,
                                dotHex: project.colorHex,
                                detail: "Project"
                                    + (project.status == .completed
                                        ? " · Completed" : "")
                                    + archivedText(project.archivedAt),
                                buttonTitle: "Unarchive",
                                identifier: "unarchive-project-\(project.id.uuidString)",
                                isBusy: busy.contains(project.id)
                            ) {
                                unarchiveProject(project)
                            }
                        }
                    }
                }
                if !model.archivedTasks.isEmpty {
                    Section {
                        ForEach(model.archivedTasks) { task in
                            actionRow(
                                title: task.title,
                                dotHex: areaColorHex(for: task),
                                detail: (task.isCompleted ? "Done" : "Open")
                                    + archivedText(task.archivedAt),
                                buttonTitle: "Unarchive",
                                identifier: "unarchive-task-\(task.id.uuidString)",
                                isBusy: busy.contains(task.id)
                            ) {
                                unarchiveTask(task)
                            }
                        }
                    } header: {
                        Text("Archived tasks")
                    } footer: {
                        Text("Unarchiving a task brings its archived subtasks "
                            + "back with it. It stays completed.")
                    }
                }
                if !doneProjects.isEmpty {
                    Section("Completed projects") {
                        ForEach(doneProjects) { project in
                            Button {
                                selectedProject = project
                            } label: {
                                simpleRow(
                                    title: project.title,
                                    dotHex: project.colorHex,
                                    detail: "Project · Completed"
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                if !doneTasks.isEmpty {
                    Section("Completed tasks") {
                        ForEach(doneTasks) { row in
                            taskRow(row)
                        }
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
        }
    }

    private func archivedText(_ date: Date?) -> String {
        date.map {
            " · Archived " + $0.formatted(date: .abbreviated, time: .omitted)
        } ?? ""
    }

    // MARK: Trash

    /// One row per deletion, newest first, titled by what was
    /// deleted. Restore brings back everything that went with it.
    /// When what it belongs to is in Trash too, the core changes
    /// nothing and the choice is asked above (`pendingRestore`).
    @ViewBuilder
    private var trashContent: some View {
        let kept = AppSettings.trashKeepDays.map {
            "Deleted items are kept in Trash for \($0) days, then removed for good."
        } ?? "Deleted items are kept in Trash until you restore them."
        if model.trashEntries.isEmpty {
            EmptyStateView(
                systemImage: Surface.trash.symbol,
                headline: "Trash is empty",
                subtitle: kept + " Nothing is in Trash right now.",
                actionTitle: "Trash settings",
                action: onOpenSettings
            )
        } else {
            List {
                Section {
                    ForEach(model.trashEntries) { entry in
                        actionRow(
                            title: trashTitle(entry),
                            dotHex: trashDotHex(entry),
                            detail: trashDetail(entry),
                            buttonTitle: "Restore",
                            identifier: "restore-trash-\(entry.id.uuidString)",
                            isBusy: busy.contains(entry.id)
                        ) {
                            restore(entry)
                        }
                    }
                } header: {
                    Text("\(model.trashEntries.count) deleted")
                } footer: {
                    Text(kept + " Restoring brings back everything that "
                        + "was deleted with an item.")
                }
                Section {
                    Button("Trash settings", action: onOpenSettings)
                        .frame(minHeight: 44)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
        }
    }

    /// The deleted items themselves (the entry's roots), by their
    /// real titles. A root the model does not load — a work block
    /// deleted on its own, which the UI never does — is named by
    /// kind rather than invented.
    private func trashTitle(_ entry: TrashEntry) -> String {
        let titles = entry.roots
            .sorted { ($0.kind.rawValue, $0.id.uuidString) < ($1.kind.rawValue, $1.id.uuidString) }
            .map { root in
                return switch root.kind {
                case .task:
                    model.trashedTasks.first { $0.id == root.id }?.title
                        ?? "Deleted task"
                case .project:
                    model.trashedProjects.first { $0.id == root.id }?.title
                        ?? "Deleted project"
                case .category:
                    model.trashedCategories.first { $0.id == root.id }?.name
                        ?? "Deleted area"
                case .routine:
                    model.trashedRoutines.first { $0.id == root.id }?.title
                        ?? "Deleted routine"
                case .workBlock: "Deleted work block"
                default: "Deleted item"
                }
            }
        return titles.isEmpty ? "Deleted item" : titles.joined(separator: ", ")
    }

    private func trashDotHex(_ entry: TrashEntry) -> String? {
        for root in entry.roots {
            switch root.kind {
            case .project:
                if let hex = model.trashedProjects.first(where: { $0.id == root.id })?.colorHex {
                    return hex
                }
            case .category:
                if let hex = model.trashedCategories.first(where: { $0.id == root.id })?.colorHex {
                    return hex
                }
            case .task:
                if let task = model.trashedTasks.first(where: { $0.id == root.id }),
                   let hex = areaColorHex(for: task) {
                    return hex
                }
            default:
                break
            }
        }
        return nil
    }

    private func trashDetail(_ entry: TrashEntry) -> String {
        var parts = [
            "Deleted " + entry.deletedAt.formatted(
                date: .abbreviated, time: .omitted
            )
        ]
        let others = entry.members.count - entry.roots.count
        if others > 0 {
            parts.append("with \(others) other item\(others == 1 ? "" : "s")")
        }
        if let keepUntil = entry.keepUntil {
            parts.append(
                "removed for good " + keepUntil.formatted(
                    date: .abbreviated, time: .omitted
                )
            )
        } else {
            parts.append("kept until restored")
        }
        return parts.joined(separator: " · ")
    }

    // MARK: Archive and Trash actions

    private func unarchiveTask(_ task: TaskItem) {
        guard !busy.contains(task.id) else { return }
        busy.insert(task.id)
        Task {
            let problem = await model.unarchiveTask(task)
            busy.remove(task.id)
            if let problem { surfaceProblem = problem }
        }
    }

    private func unarchiveProject(_ project: Project) {
        guard !busy.contains(project.id) else { return }
        busy.insert(project.id)
        Task {
            let problem = await model.unarchiveProject(project)
            busy.remove(project.id)
            if let problem { surfaceProblem = problem }
        }
    }

    private func restore(
        _ entry: TrashEntry, place: PlanningActions.RestorePlace = .ask
    ) {
        guard !busy.contains(entry.id) else { return }
        busy.insert(entry.id)
        Task {
            let outcome = await model.restoreFromTrash(entry, place: place)
            busy.remove(entry.id)
            switch outcome {
            case .restored:
                break
            case .needsPlace:
                pendingRestore = entry
            case .failed(let problem):
                surfaceProblem = problem
            }
        }
    }

    // MARK: Rows

    /// Title, area dot, one date. Open tasks select into Areas
    /// filtered to their area; completed tasks have nowhere real to
    /// go, so their rows do not pretend otherwise.
    @ViewBuilder
    private func taskRow(_ row: TaskRow) -> some View {
        let task = row.task
        let area = model.category(task.categoryID)
            ?? model.category(model.project(task.projectID)?.categoryID)
        let detail = task.isCompleted
            ? "Done" + (task.completedAt.map {
                " · " + $0.formatted(date: .abbreviated, time: .omitted)
            } ?? "")
            : task.deadline.map { "Due " + $0.text }
                ?? task.plannedDay.map { "Planned " + $0.shortText }
                ?? "Added " + task.createdAt.formatted(
                    date: .abbreviated, time: .omitted
                )
        let detailWithTags = task.tags.isEmpty
            ? detail
            : detail + " · " + task.tags.map { "+\($0)" }.joined(separator: " ")
        if task.isCompleted {
            simpleRow(title: task.title, dotHex: area?.colorHex, detail: detailWithTags)
                .opacity(0.65)
        } else {
            Button {
                onSelectArea(area?.id)
            } label: {
                simpleRow(title: task.title, dotHex: area?.colorHex, detail: detailWithTags)
            }
            .buttonStyle(.plain)
        }
    }

    /// A simple row with its one action on the trailing edge
    /// (Unarchive in Archive, Restore in Trash).
    private func actionRow(
        title: String, dotHex: String?, detail: String,
        buttonTitle: String, identifier: String, isBusy: Bool,
        action: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 10) {
            simpleRow(title: title, dotHex: dotHex, detail: detail)
            Button(buttonTitle, action: action)
                .buttonStyle(.bordered)
                .tint(Color.ink)
                .frame(minHeight: 44)
                .disabled(isBusy)
                .accessibilityIdentifier(identifier)
                .accessibilityLabel("\(buttonTitle) \(title)")
        }
    }

    /// The color of a task's area, current or trashed; an archived
    /// or trashed task may point at an area that is itself in Trash.
    private func areaColorHex(for task: TaskItem) -> String? {
        let categoryID = task.categoryID
            ?? model.project(task.projectID)?.categoryID
            ?? model.archivedProjects.first { $0.id == task.projectID }?.categoryID
            ?? model.trashedProjects.first { $0.id == task.projectID }?.categoryID
        guard let categoryID else { return nil }
        return model.category(categoryID)?.colorHex
            ?? model.trashedCategories.first { $0.id == categoryID }?.colorHex
    }

    private func simpleRow(title: String, dotHex: String?, detail: String) -> some View {
        HStack(spacing: 10) {
            Circle()
                .fill(dotHex.map { Color.fill(hex: $0) } ?? Color.hairlineStrong)
                .frame(width: 9, height: 9)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(TypeScale.body)
                    .foregroundStyle(Color.ink)
                    .lineLimit(2)
                Text(detail)
                    .font(TypeScale.subhead)
                    .foregroundStyle(Color.secondaryText)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
}

// MARK: - Welcome

/// The one-time first-launch sheet. Gated by its own UserDefaults
/// key (not a setting: Reset All Settings must not bring it back),
/// and never shown under UI tests: the UI tests launch with
/// `-uiTesting`, and the standard XCTest environment is detected
/// too. On a fresh install without either, the sheet covers the
/// rooms once.
enum WelcomeGate {
    static let seenKey = "welcome.seen.v1"

    static var shouldShow: Bool {
        !UserDefaults.standard.bool(forKey: seenKey) && !isUITesting
    }

    static func markSeen() {
        UserDefaults.standard.set(true, forKey: seenKey)
    }

    private static var isUITesting: Bool {
        let process = ProcessInfo.processInfo
        let environment = process.environment
        if environment["XCTestConfigurationFilePath"] != nil
            || environment["XCTestBundlePath"] != nil
            || environment["CALENDER_UI_TESTING"] != nil {
            return true
        }
        return process.arguments.contains {
            $0 == "-uiTesting" || $0 == "--ui-testing" || $0.hasPrefix("XCTest")
        }
    }
}

/// Three rooms, the swipe between them, and the working-hours
/// prompt. The button opens the real Settings working-hours editor;
/// nothing is set until the user saves there. Dismissing the sheet
/// any way counts as seen (`RootView` marks it on dismiss).
struct WelcomeSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var showsWorkingHours = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Welcome to Calender")
                        .font(TypeScale.roomTitle)
                        .foregroundStyle(Color.ink)
                    Text("Four rooms, side by side. Swipe between them, "
                        + "or use the labelled bar at the bottom.")
                        .font(TypeScale.subhead)
                        .foregroundStyle(Color.secondaryText)
                }

                VStack(spacing: 0) {
                    roomRow(
                        .areas,
                        text: "Your areas and the projects inside them, "
                            + "with every open task."
                    )
                    Divider()
                    roomRow(
                        .today,
                        text: "What is overdue, scheduled and to do today — "
                            + "swipe a card to act on it."
                    )
                    Divider()
                    roomRow(
                        .calendar,
                        text: "The month and week ahead, with free slots "
                            + "inside your working hours."
                    )
                    Divider()
                    roomRow(
                        .ask,
                        text: "Say what to add, move or finish, and approve "
                            + "each change. It runs on your iPhone."
                    )
                }
                .padding(.horizontal, Spacing.l)
                .cardSurface()

                Label(
                    "Swipe left or right anywhere to move between rooms.",
                    systemImage: "arrow.left.and.right"
                )
                .font(TypeScale.subhead)
                .foregroundStyle(Color.secondaryText)

                VStack(alignment: .leading, spacing: 10) {
                    Text(model.workingHours.isEmpty
                        ? "Set your working hours"
                        : "Working hours are set")
                        .font(TypeScale.headline)
                        .foregroundStyle(Color.ink)
                    Text(model.workingHours.isEmpty
                        ? "Slot suggestions land inside them, and quick capture "
                            + "warns about times outside them. Nothing is set "
                            + "until you save."
                        : "You can change them any time in Settings.")
                        .font(TypeScale.subhead)
                        .foregroundStyle(Color.secondaryText)
                    Button(model.workingHours.isEmpty
                        ? "Set working hours" : "Review working hours") {
                        showsWorkingHours = true
                    }
                    .buttonStyle(.bordered)
                    .tint(Color.ink)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("welcome-working-hours")
                }

                Button {
                    dismiss()
                } label: {
                    Text("Get started")
                        .font(TypeScale.headline)
                        .foregroundStyle(Color.page)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(Color.ink, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("welcome-get-started")
            }
            .padding(Spacing.xxl)
        }
        .background(Color.page.ignoresSafeArea())
        .presentationDragIndicator(.visible)
        .sheet(isPresented: $showsWorkingHours) {
            NavigationStack {
                WorkingHoursEditor()
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Done") { showsWorkingHours = false }
                        }
                    }
            }
            .feedbackHost()
            .presentationDragIndicator(.visible)
        }
    }

    private func roomRow(_ room: Room, text: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: room.symbol)
                .font(TypeScale.icon(20))
                .foregroundStyle(Color.ink)
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(room.rawValue)
                    .font(TypeScale.headline)
                    .foregroundStyle(Color.ink)
                Text(text)
                    .font(TypeScale.subhead)
                    .foregroundStyle(Color.secondaryText)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 14)
        .accessibilityElement(children: .combine)
    }
}
