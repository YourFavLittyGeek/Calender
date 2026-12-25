import SwiftUI
import Domain
import Application

/// The frame that all rooms share.
private struct RoomFrame<Content: View>: View {
    let title: String
    var plansToday = false
    @ViewBuilder let content: Content
    @State private var isAdding = false
    @State private var showsSettings = false

    var body: some View {
        NavigationStack {
            content
                .scrollContentBackground(.hidden)
                .background(Color.page.ignoresSafeArea())
                .navigationTitle(title)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Settings", systemImage: "gearshape") { showsSettings = true }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Add Task", systemImage: "plus") { isAdding = true }
                    }
                }
        }
        .sheet(isPresented: $isAdding) { AddTaskSheet(plansToday: plansToday) }
        .sheet(isPresented: $showsSettings) { SettingsView() }
    }
}

// MARK: - Areas

struct AreasRoom: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        RoomFrame(title: "Areas") {
            List {
                Section("All open tasks") {
                    ForEach(model.openTasks) { TaskRowView(row: $0) }
                }
                .listRowBackground(Color.card)
            }
            .overlay {
                if model.openTasks.isEmpty {
                    ContentUnavailableView("No open tasks", systemImage: "tray", description: Text("Projects and routines come in a later version."))
                }
            }
        }
    }
}

// MARK: - Today

struct TodayRoom: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        RoomFrame(title: "Today", plansToday: true) {
            List {
                if let today = model.today {
                    group("Overdue", today.overdue.indices) { index in
                        switch today.overdue[index] {
                        case .task(let row): TaskRowView(row: row)
                        case .occurrence(let row): EntryRow(entry: .occurrence(row))
                        }
                    }
                    group("Schedule", today.schedule.indices) { EntryRow(entry: today.schedule[$0]) }
                    group("To do", today.toDo.indices) { TaskRowView(row: today.toDo[$0]) }
                    group("Tomorrow", today.tomorrow.indices) { EntryRow(entry: today.tomorrow[$0]) }
                    group("Coming up", today.comingUp.indices) { TaskRowView(row: today.comingUp[$0]) }
                    group("Done", today.done.indices) { TaskRowView(row: today.done[$0]) }
                    if !today.unreadable.isEmpty {
                        Text("\(today.unreadable.count) repeating items cannot be shown by this version.").foregroundStyle(.secondary)
                    }
                }
            }
            .overlay {
                if isEmpty {
                    ContentUnavailableView("Nothing for today", systemImage: "checkmark.circle", description: Text("Tap + to add a task."))
                }
            }
        }
    }

    private var isEmpty: Bool {
        guard let today = model.today else { return false }
        return today.overdue.isEmpty && today.schedule.isEmpty && today.toDo.isEmpty && today.tomorrow.isEmpty
            && today.comingUp.isEmpty && today.done.isEmpty && today.unreadable.isEmpty
    }

    @ViewBuilder
    private func group(_ title: String, _ indices: Range<Int>, @ViewBuilder row: @escaping (Int) -> some View) -> some View {
        if !indices.isEmpty {
            Section(title) { ForEach(indices, id: \.self) { row($0) } }.listRowBackground(Color.card)
        }
    }
}

/// An event, a work block or an occurrence, by time.
private struct EntryRow: View {
    let entry: Today.Entry

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).strikethrough(isDone).foregroundStyle(isDone ? .secondary : .primary)
                Text(time).font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
            }
            Spacer()
        }
        .accessibilityElement(children: .combine)
    }

    private var title: String {
        switch entry {
        case .event(let event): event.title
        case .block(let block, _): block.title
        case .occurrence(let row): row.title
        }
    }

    private var isDone: Bool {
        switch entry {
        case .event: false
        case .block(_, let isDone): isDone
        case .occurrence(let row): row.occurrence.isCompleted
        }
    }

    private var time: String {
        func range(_ start: Date, _ end: Date) -> String {
            (min(start, end)..<max(start, end)).formatted(date: .omitted, time: .shortened)
        }
        switch entry {
        case .event(let event):
            if case .timed(let start, let end) = event.timing { return range(start, end) }
            return "All day"
        case .block(let block, _): return range(block.startDate, block.endDate)
        case .occurrence(let row): return row.occurrence.effectiveDate.formatted(date: .omitted, time: .shortened)
        }
    }
}

// MARK: - Calendar

struct CalendarRoom: View {
    var body: some View {
        RoomFrame(title: "Calendar") {
            ContentUnavailableView("Not built yet", systemImage: "calendar", description: Text("The calendar comes in a later version."))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

// MARK: - Tasks

struct TaskRowView: View {
    @Environment(AppModel.self) private var model
    let row: TaskRow

    var body: some View {
        HStack(spacing: 12) {
            Button {
                Task { await model.setCompleted(row, !row.task.isCompleted) }
            } label: {
                Image(systemName: row.task.isCompleted ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(row.task.isCompleted ? "Reopen \(row.task.title)" : "Complete \(row.task.title)")
            VStack(alignment: .leading, spacing: 2) {
                Text(row.task.title)
                    .strikethrough(row.task.isCompleted)
                    .foregroundStyle(row.task.isCompleted ? .secondary : .primary)
                if let deadline = row.task.deadline {
                    let isOverdue = !row.task.isCompleted && deadline.isOverdue(asOf: Date(), in: .current)
                    Text((isOverdue ? "Overdue: " : "Due ") + deadline.text)
                        .font(.subheadline)
                        .foregroundStyle(isOverdue ? AnyShapeStyle(Color.overdue) : AnyShapeStyle(.secondary))
                }
            }
            Spacer(minLength: 0)
        }
    }
}

extension Deadline {
    var text: String {
        switch due {
        case .moment(let date): date.formatted(date: .abbreviated, time: .shortened)
        case .day(let day): day.text
        }
    }
}

extension LocalDay {
    var text: String { start(in: .current).formatted(date: .abbreviated, time: .omitted) }
}
