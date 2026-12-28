import SwiftUI
import Domain
import Application
import Persistence

// MARK: - Working hours editor

/// Settings → Calendar and Scheduling → Working Hours. One row per
/// weekday, saved as real `WorkingHoursRule` records. Nothing is set
/// until the user saves here (or takes the one-tap preset in the
/// calendar tray) — the app never invents working hours.
struct WorkingHoursEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var drafts: [WorkingHoursDraft] = []
    @State private var isSaving = false

    /// Monday first, whatever the calendar's first weekday is: this is a
    /// work pattern, not a calendar page.
    private static let order: [Weekday] = [
        .monday, .tuesday, .wednesday, .thursday, .friday, .saturday, .sunday
    ]

    var body: some View {
        PageForm {
            Section {
                ForEach($drafts) { $draft in
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle(isOn: $draft.isWorkingDay) {
                            SettingsRowLabel(
                                title: Self.name(draft.weekday),
                                systemImage: "briefcase", tint: .brown
                            )
                        }
                        if draft.isWorkingDay {
                            HStack {
                                DatePicker(
                                    "From",
                                    selection: timeBinding($draft, start: true),
                                    displayedComponents: .hourAndMinute
                                )
                                .labelsHidden()
                                Text("to").font(TypeScale.subhead).foregroundStyle(Color.secondaryText)
                                DatePicker(
                                    "To",
                                    selection: timeBinding($draft, start: false),
                                    displayedComponents: .hourAndMinute
                                )
                                .labelsHidden()
                                Spacer()
                            }
                            if !draft.isValid {
                                Label(
                                    "The end must be after the start.",
                                    systemImage: "exclamationmark.triangle.fill"
                                )
                                .font(TypeScale.caption)
                                .foregroundStyle(Color.overdue)
                            }
                        }
                    }
                }
            } footer: {
                Text("Slot suggestions land inside these hours, and quick capture warns about times outside them. Days that are off have no working hours.")
            }

            Section {
                Button {
                    drafts = Self.order.map { weekday in
                        WorkingHoursDraft(
                            weekday: weekday,
                            isWorkingDay: weekday != .saturday && weekday != .sunday,
                            startMinutes: 9 * 60, endMinutes: 17 * 60
                        )
                    }
                } label: {
                SettingsRowLabel(title: "Use Monday to Friday, 9 to 5", systemImage: "clock", tint: .brown)
            }
            }
        }
        .settingsPaperList()
        .navigationTitle("Working Hours")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    isSaving = true
                    Task {
                        if await model.saveWorkingHours(drafts) { dismiss() }
                        isSaving = false
                    }
                }
                .disabled(isSaving || drafts.contains { !$0.isValid })
            }
        }
        .onAppear {
            guard drafts.isEmpty else { return }
            drafts = Self.order.map { weekday in
                if let rule = model.workingHours.first(where: { $0.weekday == weekday }) {
                    WorkingHoursDraft(
                        weekday: weekday,
                        isWorkingDay: rule.isWorkingDay,
                        startMinutes: rule.startMinutes,
                        endMinutes: rule.endMinutes
                    )
                } else {
                    WorkingHoursDraft(
                        weekday: weekday,
                        isWorkingDay: weekday != .saturday && weekday != .sunday,
                        startMinutes: 9 * 60, endMinutes: 17 * 60
                    )
                }
            }
        }
    }

    private func timeBinding(_ draft: Binding<WorkingHoursDraft>, start: Bool) -> Binding<Date> {
        Binding {
            let minutes = start ? draft.wrappedValue.startMinutes : draft.wrappedValue.endMinutes
            return Calendar.current.date(
                bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: Date()
            ) ?? Date()
        } set: { date in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
            let minutes = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
            if start {
                draft.wrappedValue.startMinutes = minutes
            } else {
                draft.wrappedValue.endMinutes = minutes
            }
        }
    }

    private static func name(_ weekday: Weekday) -> String {
        switch weekday {
        case .monday: "Monday"
        case .tuesday: "Tuesday"
        case .wednesday: "Wednesday"
        case .thursday: "Thursday"
        case .friday: "Friday"
        case .saturday: "Saturday"
        case .sunday: "Sunday"
        }
    }
}

// MARK: - Manage areas

/// Settings → Areas and Projects → Manage Areas. Rename, color, icon,
/// reorder, delete to Trash. New areas are created from the Areas room.
struct ManageAreasScreen: View {
    @Environment(AppModel.self) private var model
    @State private var deleting: Domain.Category?
    @State private var opened: UUID?
    @State private var editMode = EditMode.inactive

    var body: some View {
        List {
            Section {
                ForEach(model.categories) { category in
                    // A button, so that a long press opens the menu and not the page.
                    Button {
                        if !HoldMenu.isOpen { opened = category.id }
                    } label: {
                        HStack(spacing: 10) {
                            SettingsIconBadge(
                                systemImage: category.iconName,
                                tint: Color.text(hex: category.colorHex)
                            )
                            Text(category.name).font(TypeScale.body).foregroundStyle(Color.ink)
                            if category.isSystem {
                                Text("Built-in")
                                    .font(TypeScale.caption)
                                    .foregroundStyle(Color.secondaryText)
                            }
                            Spacer()
                            Text("\(taskCount(category)) tasks")
                                .font(TypeScale.caption)
                                .foregroundStyle(Color.secondaryText)
                                .monospacedDigit()
                            ManageRowArrow()
                        }
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .areaMenu(category, radius: 14)
                    // Otherwise a long press would pick the row up.
                    .moveDisabled(!editMode.isEditing)
                    .swipeActions(edge: .trailing) {
                        Button("Delete", role: .destructive) { deleting = category }
                    }
                }
                .onMove { source, destination in
                    var ids = model.categories.map(\.id)
                    ids.move(fromOffsets: source, toOffset: destination)
                    Task { await model.reorderCategories(ids) }
                }
            } footer: {
                Text("Touch and hold an area for its menu. Tap Edit and drag to reorder — the order here is the order of the area cards and filter pills. Deleting an area moves it to Trash; its tasks and projects stay, unfiled. Built-in areas can be renamed or deleted and are not recreated.")
            }
        }
        .settingsPaperList()
        .navigationTitle("Manage Areas")
        .navigationDestination(item: $opened) { id in
            if let category = model.category(id) { EditAreaScreen(category: category) }
        }
        .toolbar { EditButton() }
        .environment(\.editMode, $editMode)
        .confirmationDialog(
            deleting.map { "Delete area “\($0.name)”?" } ?? "Delete area?",
            isPresented: Binding(
                get: { deleting != nil },
                set: { if !$0 { deleting = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Delete to Trash", role: .destructive) {
                if let deleting {
                    Task { await model.trashCategory(deleting) }
                }
                deleting = nil
            }
            Button("Cancel", role: .cancel) { deleting = nil }
        } message: {
            Text("Its tasks, projects and routines stay where they are, unfiled. Undo is offered right after, and the area itself sits in Trash.")
        }
    }

    private func taskCount(_ category: Domain.Category) -> Int {
        model.allTasks.filter { $0.task.categoryID == category.id }.count
    }
}

/// The arrow that a link would have.
private struct ManageRowArrow: View {
    var body: some View {
        Image(systemName: "chevron.right")
            .font(TypeScale.icon(12))
            .foregroundStyle(Color.secondaryText)
            .accessibilityHidden(true)
    }
}

struct EditAreaScreen: View {
    let category: Domain.Category
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var colorHex: String
    @State private var iconName: String
    @State private var isSaving = false

    private let icons = ["tag", "briefcase", "person", "house", "book", "heart", "star", "leaf"]

    init(category: Domain.Category) {
        self.category = category
        _name = State(initialValue: category.name)
        _colorHex = State(initialValue: category.colorHex)
        _iconName = State(initialValue: category.iconName)
    }

    var body: some View {
        PageForm {
            Section("Name") {
                TextField("Area name", text: $name)
            }
            Section("Color") {
                ColorChoiceRow(selectedHex: $colorHex)
            }
            Section("Icon") {
                HStack(spacing: 6) {
                    ForEach(icons, id: \.self) { icon in
                        Button {
                            iconName = icon
                        } label: {
                            Image(systemName: icon)
                                .font(TypeScale.icon(.row))
                                .foregroundStyle(
                                    iconName == icon
                                        ? AnyShapeStyle(Color.text(hex: colorHex))
                                        : AnyShapeStyle(Color.secondaryText)
                                )
                                .frame(minWidth: 40, minHeight: 44)
                                .background(
                                    iconName == icon
                                        ? Color.fill(hex: colorHex).opacity(0.14)
                                        : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                                )
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(icon)
                        .accessibilityAddTraits(iconName == icon ? .isSelected : [])
                    }
                }
            }
        }
        .settingsPaperList()
        .navigationTitle(category.name)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    isSaving = true
                    Task {
                        if await model.updateCategory(
                            category, name: name, colorHex: colorHex, iconName: iconName
                        ) { dismiss() }
                        isSaving = false
                    }
                }
                .disabled(
                    isSaving
                        || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                )
            }
        }
    }
}

// MARK: - Manage projects

/// Settings → Areas and Projects → Manage Projects. Rename, move to an
/// area, color, progress method, archive, delete to Trash.
struct ManageProjectsScreen: View {
    @Environment(AppModel.self) private var model
    @State private var opened: UUID?

    var body: some View {
        PageList {
            Section {
                if model.projects.isEmpty {
                    Text("No projects yet. Create one from the Areas room.")
                        .font(TypeScale.body)
                        .foregroundStyle(Color.secondaryText)
                }
                ForEach(model.projects) { project in
                    Button {
                        if !HoldMenu.isOpen { opened = project.id }
                    } label: {
                        HStack(spacing: 10) {
                            SettingsIconBadge(
                                systemImage: "folder",
                                tint: Color.text(hex: project.colorHex)
                            )
                            VStack(alignment: .leading, spacing: 1) {
                                Text(project.title).font(TypeScale.body).foregroundStyle(Color.ink)
                                Text(areaName(project))
                                    .font(TypeScale.caption)
                                    .foregroundStyle(Color.secondaryText)
                            }
                            Spacer(minLength: 0)
                            ManageRowArrow()
                        }
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .projectMenu(project, radius: 14)
                }
            } footer: {
                Text("Touch and hold a project for its menu. Archiving puts a project away and takes it out of Areas. You can bring it back from Archive in the menu.")
            }
        }
        .settingsPaperList()
        .navigationTitle("Manage Projects")
        .navigationDestination(item: $opened) { id in
            if let project = model.project(id) { EditProjectScreen(project: project) }
        }
    }

    private func areaName(_ project: Project) -> String {
        project.categoryID.flatMap { model.category($0)?.name } ?? "No area"
    }
}

struct EditProjectScreen: View {
    let project: Project
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var categoryID: UUID?
    @State private var colorHex: String
    @State private var progressMethod: ProjectProgressMethod
    @State private var isSaving = false
    @State private var confirmsArchive = false
    @State private var confirmsDelete = false

    init(project: Project) {
        self.project = project
        _title = State(initialValue: project.title)
        _categoryID = State(initialValue: project.categoryID)
        _colorHex = State(initialValue: project.colorHex)
        _progressMethod = State(initialValue: project.progressMethod == .milestoneBased ? .taskCount : project.progressMethod)
    }

    var body: some View {
        PageForm {
            Section("Name") {
                TextField("Project name", text: $title)
            }
            Section {
                RowPicker("Area", selection: $categoryID) {
                    Text("No area").tag(UUID?.none)
                    ForEach(model.categories) { category in
                        Text(category.name).font(TypeScale.body).foregroundStyle(Color.ink).tag(UUID?.some(category.id))
                    }
                }
                RowPicker("Progress", selection: $progressMethod) {
                    ForEach(
                        [ProjectProgressMethod.taskCount, .manual],
                        id: \.self
                    ) { method in
                        Text(method.settingsTitle).tag(method)
                    }
                }
            }
            Section("Color") {
                ColorChoiceRow(selectedHex: $colorHex)
            }
            Section {
                Button { confirmsArchive = true } label: {
                SettingsRowLabel(title: "Archive Project", systemImage: "archivebox", tint: .brown)
            }
                Button(role: .destructive) {
                    confirmsDelete = true
                } label: {
                SettingsRowLabel(title: "Delete Project to Trash", systemImage: "trash", tint: .red)
            }
            }
        }
        .settingsPaperList()
        .navigationTitle(project.title)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    isSaving = true
                    Task {
                        if await model.updateProject(
                            project, title: title, categoryID: categoryID,
                            colorHex: colorHex, progressMethod: progressMethod
                        ) { dismiss() }
                        isSaving = false
                    }
                }
                .disabled(
                    isSaving
                        || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                )
            }
        }
        .confirmationDialog(
            "Archive “\(project.title)”?",
            isPresented: $confirmsArchive, titleVisibility: .visible
        ) {
            Button("Archive") {
                Task { await model.archiveProject(project) }
                dismiss()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("It leaves Areas and Manage Projects. You can bring it back from Archive in the menu.")
        }
        .confirmationDialog(
            "Delete “\(project.title)”?",
            isPresented: $confirmsDelete, titleVisibility: .visible
        ) {
            Button("Delete to Trash", role: .destructive) {
                Task { await model.trashProject(project) }
                dismiss()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The project and its tasks go to Trash together. Undo is offered right after.")
        }
    }
}

// MARK: - Backup and restore

/// Settings → Data and Backup → Backups. Real daily backups, back up
/// now, and restore — restoring keeps the present state as a backup
/// first, and the core refuses a damaged backup without changing
/// anything.
struct BackupRestoreScreen: View {
    @Environment(AppModel.self) private var model
    @State private var restoring: Backups.Backup?
    @State private var isWorking = false

    var body: some View {
        PageList {
            Section {
                LabeledContent {
                    Text(model.newestBackup?.text ?? "None yet")
                        .font(TypeScale.subhead)
                        .foregroundStyle(Color.secondaryText)
                        .monospacedDigit()
                } label: {
                    SettingsRowLabel(title: "Newest backup", systemImage: "clock.arrow.circlepath", tint: .blue)
                }
                Button {
                    isWorking = true
                    Task {
                        await model.backupNow()
                        isWorking = false
                    }
                } label: {
                SettingsRowLabel(title: "Back Up Now", systemImage: "externaldrive", tint: .blue)
            }
                .disabled(isWorking)
                if let status = model.backupStatus {
                    Text(status)
                        .font(TypeScale.caption)
                        .foregroundStyle(Color.secondaryText)
                }
            } footer: {
                Text("A backup is made each day you use the app; the newest 7 days are kept, and before them the last day of each of 4 weeks. Backing up again on the same day does nothing — today's backup already exists.")
            }

            Section("Restore") {
                if model.backupList.isEmpty {
                    Text("No backups yet.")
                        .font(TypeScale.body)
                        .foregroundStyle(Color.secondaryText)
                }
                ForEach(model.backupList, id: \.file) { backup in
                    Button {
                        restoring = backup
                    } label: {
                        HStack(spacing: 10) {
                            SettingsIconBadge(
                                systemImage: "arrow.counterclockwise", tint: .blue
                            )
                            VStack(alignment: .leading, spacing: 1) {
                                Text(backup.day?.text ?? "Before last restore")
                                    .font(TypeScale.body)
                                    .foregroundStyle(Color.ink)
                                if backup.day == nil {
                                    Text("The state kept before the last restore")
                                        .font(TypeScale.caption)
                                        .foregroundStyle(Color.secondaryText)
                                }
                            }
                            Spacer()
                        }
                    }
                    .disabled(isWorking)
                }
            }
        }
        .settingsPaperList()
        .navigationTitle("Backups")
        .confirmationDialog(
            restoring.map {
                "Restore the backup from \($0.day?.text ?? "before the last restore")?"
            } ?? "Restore backup?",
            isPresented: Binding(
                get: { restoring != nil },
                set: { if !$0 { restoring = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Restore", role: .destructive) {
                if let restoring {
                    isWorking = true
                    Task {
                        await model.restore(restoring)
                        isWorking = false
                    }
                }
                restoring = nil
            }
            Button("Cancel", role: .cancel) { restoring = nil }
        } message: {
            Text("Everything goes back to that backup. The present state is kept as a backup first, so this can be undone by restoring that copy. If the backup is damaged, nothing changes.")
        }
    }
}
