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
                    Text("Days, times, “by Friday”, “for 30 min” and ! for priority are understood in English.")
                }
                if !entry.title.isEmpty {
                    Section("Will be saved as") {
                        LabeledContent("Title", value: entry.title)
                        ForEach(entry.parts.indices, id: \.self) { index in
                            let (name, value) = entry.parts[index].value.description
                            LabeledContent(name, value: value)
                        }
                    }
                }
            }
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
            // If it fails, the sheet closes so that the message can appear, and nothing was saved.
            _ = await model.add(entry)
            dismiss()
        }
    }
}

private extension TypedEntry.Value {
    var description: (name: String, value: String) {
        switch self {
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
        case .project: return ("Project", "")
        case .category: return ("Category", "")
        }
    }
}
