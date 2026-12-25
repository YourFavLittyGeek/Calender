import SwiftUI
import Domain
import Application

/// A task in any list. Everything you can do with it is in the menu at its end.
struct TaskRowView: View {
    @Environment(AppModel.self) private var model
    let task: TaskItem
    /// The title with marked parts, in search.
    var title: AttributedString?

    var body: some View {
        HStack(spacing: 12) {
            Button {
                Task { await model.setCompleted(task, !task.isCompleted) }
            } label: {
                Image(systemName: task.isCompleted ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(task.isCompleted ? "Reopen \(task.title)" : "Complete \(task.title)")
            VStack(alignment: .leading, spacing: 2) {
                Text(title ?? AttributedString(task.title))
                    .strikethrough(task.isCompleted)
                    .foregroundStyle(task.isCompleted ? .secondary : .primary)
                if let category {
                    Label(category.name, systemImage: category.iconName)
                        .font(.subheadline)
                        .foregroundStyle(Color(Tone(stored: category.colorHex)))
                }
                if let deadline = task.deadline {
                    let isOverdue = !task.isCompleted && deadline.isOverdue(asOf: Date(), in: .current)
                    Text((isOverdue ? "Overdue: " : "Due ") + deadline.text)
                        .font(.subheadline)
                        .foregroundStyle(isOverdue ? AnyShapeStyle(Color.overdue) : AnyShapeStyle(.secondary))
                }
            }
            Spacer(minLength: 0)
            Menu {
                actions
            } label: {
                Image(systemName: "ellipsis").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("Actions for \(task.title)")
        }
        .buttonStyle(.plain)
    }

    private var category: Domain.Category? { model.categories.first { $0.id == task.categoryID } }

    @ViewBuilder
    private var actions: some View {
        if !task.isCompleted {
            Button("Plan for Today", systemImage: "sun.max") { run { await $0.plan(task, daysFromToday: 0) } }
            Button("Plan for Tomorrow", systemImage: "sunrise") { run { await $0.plan(task, daysFromToday: 1) } }
            if task.plannedDay != nil {
                Button("Remove Planned Day", systemImage: "calendar.badge.minus") { run { await $0.plan(task, daysFromToday: nil) } }
            }
        }
        Menu("Area", systemImage: "square.grid.2x2") {
            Picker("Area", selection: Binding { task.categoryID } set: { id in
                run { await $0.setCategory(task, $0.categories.first { $0.id == id }) }
            }) {
                Text("None").tag(UUID?.none)
                ForEach(model.categories) { Label($0.name, systemImage: $0.iconName).tag(UUID?.some($0.id)) }
            }
        }
        Divider()
        if task.isArchived {
            Button("Take out of Archive", systemImage: "tray.and.arrow.up") { run { await $0.setArchived(task, false) } }
        } else if task.isCompleted {
            Button("Archive", systemImage: "archivebox") { run { await $0.setArchived(task, true) } }
        }
        Button("Move to Trash", systemImage: "trash", role: .destructive) { run { await $0.moveToTrash(task.recordID) } }
    }

    private func run(_ action: @escaping @MainActor (AppModel) async -> Void) { Task { await action(model) } }
}

extension Deadline {
    var text: String {
        switch due {
        case .moment(let date): date.formatted(date: .abbreviated, time: .shortened)
        case .day(let day): day.text
        }
    }
}
