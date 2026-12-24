# Calender

Temporary repository name for a standalone, local-first personal productivity & planning app for iPhone, iPad, and Mac.

## Status

- **Phase 0:** Product foundation, audit, and architecture plan (completed).
- **Phase 1:** Core Swift Package (`Packages/Core`) with `Domain`, `RecurrenceEngine`, `SchedulingEngine`, `Application`, unit tests, and GitHub Actions macOS CI workflow.
- **No SwiftUI interface yet:** UI and persistence layers are scheduled for later phases.

## Structure

- `Packages/Core/` — Swift 6.0 package targeting iOS 18 and macOS 15.
  - `Sources/Domain/` — Pure Swift models, validation, dependency cycle detection, and project progress calculation.
  - `Sources/RecurrenceEngine/` — DST-safe recurrence expansion, month-end anchoring, exceptions, deduplication, and routine streaks.
  - `Sources/SchedulingEngine/` — Working hours, available slots, conflict warnings, and non-destructive slot suggestions.
  - `Sources/Application/` — Repository protocols and `PlanningCoordinator`.
  - `Tests/` — `DomainTests`, `RecurrenceEngineTests`, `SchedulingEngineTests`.
- `docs/` — Architecture, domain model, and Phase 1 implementation notes.
- `.github/workflows/swift-core.yml` — macOS CI running `swift build` and `swift test`.

## Running Tests (macOS / Xcode)

```bash
cd Packages/Core
swift build
swift test
```

> Note: This repository was developed on a Linux host without `swift`/`xcodebuild` installed. Actual compilation and test execution happen on macOS or in GitHub Actions (`macos-15`).