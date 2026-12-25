import SwiftUI
import Domain
import Application

/// The frame that all rooms share.
private struct RoomFrame<Content: View>: View {
    let title: String
    var plansToday = false
    @ViewBuilder let content: Content
    @Environment(AppModel.self) private var model
    @Environment(\.openPanel) private var open

    var body: some View {
        NavigationStack {
            content
                .onPage()
                .navigationTitle(title)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Menu("Menu", systemImage: "line.3.horizontal") {
                            Button(inboxTitle, systemImage: "tray") { open(.inbox) }
                            Button("Search", systemImage: "magnifyingglass") { open(.search) }
                            Button("Archive", systemImage: "archivebox") { open(.archive) }
                            Button("Trash", systemImage: "trash") { open(.trash) }
                            Divider()
                            Button("Settings", systemImage: "gearshape") { open(.settings) }
                        }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Add Task", systemImage: "plus") { open(.add(plansToday: plansToday)) }
                    }
                }
        }
    }

    private var inboxTitle: String {
        let count = model.today?.inboxCount ?? 0
        return count == 0 ? "Inbox" : "Inbox (\(count))"
    }
}

// MARK: - Areas

struct AreasRoom: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        RoomFrame(title: "Areas") {
            List {
                Section("All open tasks") {
                    ForEach(model.openTasks) { TaskRowView(task: $0.task) }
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
                        case .task(let row): TaskRowView(task: row.task)
                        case .occurrence(let row): EntryRow(entry: .occurrence(row))
                        }
                    }
                    group("Schedule", today.schedule.indices) { EntryRow(entry: today.schedule[$0]) }
                    group("To do", today.toDo.indices) { TaskRowView(task: today.toDo[$0].task) }
                    group("Tomorrow", today.tomorrow.indices) { EntryRow(entry: today.tomorrow[$0]) }
                    group("Coming up", today.comingUp.indices) { TaskRowView(task: today.comingUp[$0].task) }
                    group("Done", today.done.indices) { TaskRowView(task: today.done[$0].task) }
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

