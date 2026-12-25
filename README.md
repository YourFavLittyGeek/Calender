# Calender

Temporary repository name for a standalone, local-first personal productivity & planning app for iPhone, iPad, and Mac.

## Status

- **Phase 0:** Audit and architecture plan: [docs/phase-0-plan.md](docs/phase-0-plan.md) (architecture approved 2026-12-24).
- **Phase 1:** Core Swift Package (`Packages/Core`) with `Domain`, `RecurrenceEngine`, `SchedulingEngine`, `Application`, unit tests, and GitHub Actions macOS CI workflow.
- **Phase 1.2:** Core repair, merged: [docs/phase-1.2-report.md](docs/phase-1.2-report.md).
- **Phase C1:** Schedule history, pauses and zone-free days, with the C1.1 policy corrections, awaiting review: [docs/c1-report.md](docs/c1-report.md).
- **No SwiftUI interface yet:** UI and persistence layers are scheduled for later phases.

## Structure

- `Packages/Core/` — Swift 6.0 package targeting iOS 18 and macOS 15.
  - `Sources/Domain/` — Pure Swift models, validation, dependency and parent cycle detection, and project progress calculation.
  - `Sources/RecurrenceEngine/` — Recurrence expansion that is safe across clock changes and travel, schedule changes, pauses, and routine streaks.
  - `Sources/SchedulingEngine/` — Working hours, available slots, conflict warnings, and non-destructive slot suggestions.
  - `Sources/Application/` — Repository protocols and `PlanningCoordinator`.
  - `Tests/` — `DomainTests`, `RecurrenceEngineTests`, `SchedulingEngineTests`.
- `docs/` — Architecture, domain model, and phase reports.
- `.github/workflows/swift-core.yml` — macOS and Linux CI.

## Running Tests (macOS or Linux)

```bash
cd Packages/Core
swift build
swift test
```

> `Packages/Core` also builds and passes its tests on Linux with the swift.org toolchain (checked with Swift 6.2). App targets will need macOS and Xcode.