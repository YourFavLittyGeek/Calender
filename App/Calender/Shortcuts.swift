import Foundation
import AppIntents

// MARK: - Shortcuts & Siri
//
// Five intents, thin wrappers over ShortcutCommandsShared.swift:
// Add Task queues a PendingCapture the app drains through the
// quick-capture parser; Complete Next / Schedule Next Tomorrow /
// Start Focus queue the same PendingNotificationAction a widget
// check, sunrise or play tap queues (one queue, one drain, undo
// in History); What's Left reads the widget snapshot, so
// hide-task-titles privacy holds for spoken answers too.
//
// Tiles tap to run — they are buttons already; no swipe here.
// Settings → Shortcuts lists the phrases. See
// docs/shortcuts-design.md.

/// "Add a task in Calender" — text is parsed as quick capture
/// ("Call plumber tomorrow 9am @Life"), the optional date plans
/// it for that day (a day typed in the text still wins).
struct AddTaskIntent: AppIntent {
    static let title: LocalizedStringResource = "Add Task"
    static let description = IntentDescription(
        "Adds a task to Calender. The text is understood like quick capture: dates, times, @Area and #Project included."
    )
    static var parameterSummary: some ParameterSummary {
        Summary("Add \(\.$text) to Calender") {
            \.$date
        }
    }

    @Parameter(title: "Task", requestValueDialog: "What is the task?")
    var text: String

    @Parameter(title: "Date")
    var date: Date?

    // No text here: an empty one would count as given, and Siri
    // would not ask for it.
    init() {}

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw $text.needsValueError("What is the task?")
        }
        var plannedDay: String?
        if let date {
            let parts = Calendar.current.dateComponents(
                [.year, .month, .day], from: date
            )
            if let year = parts.year, let month = parts.month,
               let day = parts.day {
                plannedDay = String(
                    format: "%04d-%02d-%02d", year, month, day
                )
            }
        }
        PendingCapture.enqueue(PendingCapture(
            id: UUID().uuidString,
            text: trimmed,
            notes: "",
            plannedDay: plannedDay,
            source: .shortcut,
            queuedAt: Date()
        ))
        return .result(dialog: "Sent to Calender: \(trimmed).")
    }
}

/// Complete today's next task — the widget check, by voice.
struct CompleteNextTaskIntent: AppIntent {
    static let title: LocalizedStringResource = "Complete Next Task"
    static let description = IntentDescription(
        "Completes the next open task for today, the one the widget shows first. Undo is in Calender's History."
    )

    init() {}

    func perform() async throws -> some IntentResult & ProvidesDialog {
        .result(dialog: IntentDialog(stringLiteral: ShortcutCommands.completeNext()))
    }
}

/// Schedule today's next task to tomorrow — the widget sunrise,
/// by voice. Planned day moves; a deadline stays where it is.
struct ScheduleNextTomorrowIntent: AppIntent {
    static let title: LocalizedStringResource = "Schedule Next Task Tomorrow"
    static let description = IntentDescription(
        "Moves today's next open task to tomorrow. Its deadline, if any, does not move. Undo is in Calender's History."
    )

    init() {}

    func perform() async throws -> some IntentResult & ProvidesDialog {
        .result(dialog: IntentDialog(
            stringLiteral: ShortcutCommands.scheduleNextTomorrow()
        ))
    }
}

/// Start Focus on the next open task. Opens Calender: a session
/// is only real with the app running, never faked from outside.
struct StartFocusIntent: AppIntent {
    static let title: LocalizedStringResource = "Start Focus"
    static let description = IntentDescription(
        "Opens Calender and starts Focus on the next open task."
    )
    static var openAppWhenRun: Bool { true }

    init() {}

    func perform() async throws -> some IntentResult & ProvidesDialog {
        .result(dialog: IntentDialog(stringLiteral: ShortcutCommands.startFocus()))
    }
}

/// What's left today: count, overdue, next task — titles only
/// when they are not hidden.
struct WhatsLeftTodayIntent: AppIntent {
    static let title: LocalizedStringResource = "What's Left Today"
    static let description = IntentDescription(
        "Says how many tasks are left today and what is next."
    )

    init() {}

    func perform() async throws
        -> some IntentResult & ReturnsValue<String> & ProvidesDialog
    {
        let text = ShortcutCommands.whatsLeft()
        return .result(value: text, dialog: IntentDialog(stringLiteral: text))
    }
}

/// The Siri phrases. Every phrase names the app, as App Intents
/// requires; Settings → Shortcuts shows the same list.
struct CalenderAppShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: AddTaskIntent(),
            phrases: [
                "Add a task in \(.applicationName)",
                "Add task to \(.applicationName)",
                "New task in \(.applicationName)",
            ],
            shortTitle: "Add Task",
            systemImageName: "plus.circle"
        )
        AppShortcut(
            intent: CompleteNextTaskIntent(),
            phrases: [
                "Complete next task in \(.applicationName)",
                "Complete the next task in \(.applicationName)",
                "Done with next task in \(.applicationName)",
            ],
            shortTitle: "Complete Next",
            systemImageName: "checkmark.circle"
        )
        AppShortcut(
            intent: ScheduleNextTomorrowIntent(),
            phrases: [
                "Schedule next task tomorrow in \(.applicationName)",
                "Move next task to tomorrow in \(.applicationName)",
            ],
            shortTitle: "Schedule Tomorrow",
            systemImageName: "sunrise"
        )
        AppShortcut(
            intent: StartFocusIntent(),
            phrases: [
                "Start Focus in \(.applicationName)",
                "Focus on next task in \(.applicationName)",
            ],
            shortTitle: "Start Focus",
            systemImageName: "scope"
        )
        AppShortcut(
            intent: WhatsLeftTodayIntent(),
            phrases: [
                "What's left today in \(.applicationName)",
                "What is left in \(.applicationName)",
                "How many tasks left in \(.applicationName)",
            ],
            shortTitle: "What's Left",
            systemImageName: "sun.max"
        )
    }
}
