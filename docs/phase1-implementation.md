# Phase 1 Implementation Notes

> Historical. Phase 1.2 changed much of this; see [phase-1.2-report.md](phase-1.2-report.md). In particular, custom recurrence listed below is not implemented.

## Scope Implemented

- `Packages/Core/Package.swift` (Swift 6.0, `.iOS(.v18)`, `.macOS(.v15)`)
- `Domain`: enums, errors, `Deadline`, `AttachmentReference`, `Category`, `TaskItem`, `TaskDependency`, `ScheduledWorkBlock`, `CalendarEventSnapshot`, `Reminder`, `Project`, `Milestone`, `RecurrenceRule`, `RecurrenceException`, `Routine`, `ActivityLogEntry`, `WorkingHoursRule`, `DependencyValidator`, `ProjectProgressCalculator`.
- `RecurrenceEngine`: daily, weekly, selected weekdays, monthly (month-end anchored), quarterly, yearly, every-X-days, custom, end dates, occurrence limits, skipped/rescheduled/completed exceptions, duplicate prevention, DST-safe calendar arithmetic, and routine streak calculation.
- `SchedulingEngine`: configurable weekday working hours, busy-interval merging, free-slot calculation, conflict warnings, and non-destructive slot suggestions.
- `Application`: repository protocols and `PlanningCoordinator`.
- Unit tests: `DomainTests`, `RecurrenceEngineTests`, `SchedulingEngineTests`.
- CI: `.github/workflows/swift-core.yml` running `swift build` and `swift test --parallel` on `macos-15`.

## Known Limitations

- The development host runs Ubuntu 24.04 without `swift`, `xcodebuild`, or `xcrun`. Compilation and test execution could **not** be performed locally here; they must be verified by the GitHub Actions `macos-15` workflow or locally on macOS with Xcode.
- Persistence (SwiftData), Keychain, EventKit, Google OAuth, notifications, AI providers, and SwiftUI are intentionally deferred to later phases.
