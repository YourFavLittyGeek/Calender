import Foundation
import Domain
import Application
import Persistence

/// The only place that turns errors into sentences.
enum ErrorText {
    static func text(for error: any Error) -> String {
        switch error {
        case let error as DomainError: text(for: error)
        case let error as ActionError: text(for: error)
        case StoreError.changedMeanwhile: "This was changed in the meantime. Please try again."
        case StoreError.cannotUndo(_, .erased): "This cannot be undone, because something in it was removed for good."
        case StoreError.cannotUndo: "This cannot be undone, because something in it was changed again since."
        case StorageError.newerVersion:
            "Your data was saved by a newer version of the app. Install that version to open it. Nothing was changed."
        case StorageError.damagedDatabase:
            "The file with your data is damaged. It was left as it is, and your backups are still there."
        case StorageError.openingTimedOut: "Your data is in use by something else. Please try again."
        default: "That did not work, and nothing was changed. (\(error))"
        }
    }

    private static func text(for error: ActionError) -> String {
        switch error {
        case .notFound: "This no longer exists."
        case .notRepeating: "This does not repeat."
        case .notCompleted(let ids): ids.count == 1 ? "Complete it first." : "Complete all \(ids.count) of them first."
        case .someFailed(let failures): failures.values.first.map(text) ?? "That did not work, and nothing was changed."
        case .cannotTrash: "This cannot be moved to Trash."
        case .notInSameList: "These two are not in the same list."
        case .focusAlreadyActive: "A focus session is already running."
        case .unknownNames(let names): "There is no project or area called \(names.formatted())."
        }
    }

    private static func text(for error: DomainError) -> String {
        switch error {
        // Forms
        case .emptyTitle: "Please enter a title."
        case .invalidDuration: "The duration must be longer than zero."
        case .invalidDateRange: "The end must be after the start."
        case .invalidLocalDay, .invalidTimeOfDay: "This date or time does not exist."
        case .invalidColor: "This color cannot be used."
        case .invalidBudgetAmount: "The budget cannot be negative."
        case .missingCurrency: "Choose a currency for the budget."
        case .invalidManualProgress: "Progress must be between 0 and 100 %."
        case .invalidWorkingHours: "Working hours must end after they begin."
        case .invalidReminderTime: "Choose either a time or how long before."

        // Subtasks and dependencies
        case .selfParent: "A task cannot be its own subtask."
        case .parentCycle: "This would make the task a subtask of itself."
        case .selfDependency: "A task cannot wait for itself."
        case .duplicateDependency: "It already waits for this task."
        case .dependencyCycle: "These tasks would wait for each other."
        case .dependencyWithinHierarchy: "A task cannot wait for its own subtask, or the other way round."

        // Repetition
        case .invalidRecurrenceInterval: "The interval must be at least 1."
        case .invalidOccurrenceLimit: "It must take place at least once."
        case .invalidAnchorDayOfMonth, .invalidMonthlyPosition: "This day of the month does not exist."
        case .emptyWeekdaySelection: "Choose at least one weekday."
        case .weekdaysNotUsed: "Weekdays can only be chosen for some repetitions."
        case .conflictingRecurrenceEnd: "Choose only one way to end the repetition."
        case .missingRecurrenceStart: "Choose when the repetition starts."
        case .unsupportedCustomRecurrence: "This version cannot calculate this repetition. It is kept as it is."

        // Changes of the schedule, and pauses
        case .scheduleChangeInPast: "A schedule can only be changed from today on."
        case .conflictingScheduleChange(let day): "Another change already begins on \(day.text)."
        case .scheduleStartsBeforeEffectiveDay: "The new schedule cannot start before the change begins."
        case .scheduleChangeWouldHideCompletion: "Something is already completed on that day. Choose a later day."
        case .occurrenceLimitBelongsToSeries: "The number of times counts for the whole series and cannot be changed here."
        case .notRepeating: "This does not repeat."
        case .alreadyRepeating: "This repeats already."
        case .alreadyStopped: "The repetition has already ended."
        case .invalidDayRange: "The last day must not be before the first."
        case .overlappingPause: "There is already a pause at that time."
        case .pauseInPast: "This would change past days, so it needs your confirmation."
        case .unknownPause: "This pause no longer exists."
        case .pauseUnchanged: "Nothing about the pause was changed."
        case .notPaused(let day): "There is no pause on \(day.text)."

        // One occurrence
        case .noOccurrence(let day): "It does not take place on \(day.text)."
        case .noOccurrenceRecord(let day): "There is nothing to undo on \(day.text)."
        case .occurrenceAlreadyCompleted: "This is already completed."
        case .occurrenceSkipped: "This was skipped."
        case .occurrencePaused: "It is paused on that day."
        case .occurrenceInPast: "This day is over, so it needs your confirmation."
        case .notInPast: "Only a past day needs confirmation."
        case .completionInFuture: "The time of completion cannot be in the future."
        case .occurrenceLimitReached(let limit): "It has already taken place all \(limit) times."
        case .cannotCompleteRepeatingTask: "This task repeats. Complete one day, or end the repetition first."

        // Focus
        case .focusNotRunning: "The focus session is not running."
        case .focusNotPaused: "The focus session is not paused."
        case .focusFinished: "The focus session has already ended."

        // Damaged or older data. Not something the user entered.
        case .invalidScheduleHistory, .unknownScheduleVersion, .foreignOccurrenceRecord, .duplicateOccurrenceRecord,
             .missingOverrideDate, .completionTimeWithoutCompletion, .legacyTimeZoneRequired, .recurrenceExpansionLimitExceeded:
            "This item was saved in a way that this version cannot read. It was left as it is."
        }
    }
}

extension LocalDay {
    var text: String { start(in: .current).formatted(date: .abbreviated, time: .omitted) }
}
