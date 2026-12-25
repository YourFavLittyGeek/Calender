import SwiftUI
import Domain
import Application

/// Typed entry. Shows what was understood before anything is saved.
struct AddTaskSheet: View {
    let plansToday: Bool
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var isSaving = false
    @FocusState private var isFocused: Bool

    var body: some View {
        let entry = model.understood(text, plannedToday: plansToday)
        NavigationStack {
            Form {
                Section {
                    TextField("Call Mia tomorrow at 3pm", text: $text)
                        .focused($isFocused)
                        .submitLabel(.done)
                        .onSubmit { save(entry) }
                        .accessibilityIdentifier("task-text")
                } footer: {
                    Text("Days, times, “by Friday”, “for 30 min”, ! for priority and @area are understood in English.")
                }
                if !entry.title.isEmpty {
                    Section("Will be saved as") {
                        LabeledContent("Title", value: entry.title)
                        ForEach(entry.parts.indices, id: \.self) { index in
                            let (name, value) = describe(entry.parts[index].value)
                            LabeledContent(name, value: value)
                        }
                    }
                }
            }
            .onPage()
            .navigationTitle("Add Task")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save(entry) }.disabled(entry.title.isEmpty || isSaving)
                }
            }
        }
        .onAppear { isFocused = true }
    }

    private func save(_ entry: TypedEntry) {
        guard !entry.title.isEmpty, !isSaving else { return }
        isSaving = true
        Task {
            // If it fails, a message says why, and what you typed stays.
            if await model.add(entry) { dismiss() }
            isSaving = false
        }
    }

    private func describe(_ part: TypedEntry.Value) -> (name: String, value: String) {
        switch part {
        case .when(let when):
            let name = switch when.meaning {
            case .plannedDay: "Planned for"
            case .scheduled: "Scheduled"
            case .deadline: "Due"
            }
            let time = when.time.flatMap { try? LocalDateTime(day: when.day, hour: $0.hour, minute: $0.minute).date(in: .current) }
            return (name, time?.formatted(date: .abbreviated, time: .shortened) ?? when.day.text)
        case .duration(let seconds):
            return ("Takes", Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes])))
        case .priority(let priority):
            let value = switch priority {
            case .low: "Low"
            case .medium: "Medium"
            case .high: "High"
            case .urgent: "Urgent"
            }
            return ("Priority", value)
        case .project(.known(let id)): return ("Project", model.projects.first { $0.id == id }?.title ?? "")
        case .category(.known(let id)): return ("Area", model.categories.first { $0.id == id }?.name ?? "")
        case .project(.unknown(let name)): return ("Project", name)
        case .category(.unknown(let name)): return ("Area", name)
        }
    }
}
