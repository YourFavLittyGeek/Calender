# Calender

Temporary repository name for a standalone, local-first personal productivity & planning app. **The first release is for iPhone only** (iOS 18 or later). iPad and Mac are deferred: [platform strategy](docs/PRODUCT_PLATFORM_STRATEGY.md).

Current plan: [roadmap](docs/DEVELOPMENT_ROADMAP.md) · [testing and CI policy](docs/IOS_TESTING_AND_CI_POLICY.md) · [release acceptance](docs/IPHONE_RELEASE_ACCEPTANCE.md) · [iOS CI proposal](docs/I1_IOS_CI_PROPOSAL.md)

## Status

- **Phase 0:** Audit and architecture plan: [docs/phase-0-plan.md](docs/phase-0-plan.md) (architecture approved 2026-12-24).
- **Phase 1:** Core Swift Package (`Packages/Core`) with `Domain`, `RecurrenceEngine`, `SchedulingEngine`, `Application`, unit tests, and GitHub Actions macOS CI workflow.
- **Phase 1.2:** Core repair, merged: [docs/phase-1.2-report.md](docs/phase-1.2-report.md).
- **Phase C1:** Schedule history, pauses and zone-free days, with the C1.1 policy corrections, awaiting review: [docs/c1-report.md](docs/c1-report.md).
- **App:** a first version with three rooms: [docs/app.md](docs/app.md).

## Structure

- `App/` — The iPhone app, and how to install it ([app](docs/app.md)).
- `Packages/Core/` — Swift 6.0 package targeting iOS 18 and macOS 15.
- `Packages/Persistence/` — The database, backups and export ([S1](docs/s1-storage.md)). Uses GRDB. On Linux it needs `libsqlite3-dev`.
  - `Sources/Domain/` — Pure Swift models, validation, dependency and parent cycle detection, and project progress calculation.
  - `Sources/RecurrenceEngine/` — Recurrence expansion that is safe across clock changes and travel, schedule changes, pauses, and routine streaks.
  - `Sources/SchedulingEngine/` — Working hours, available slots, conflict warnings, and non-destructive slot suggestions.
  - `Sources/Application/` — Repository protocols and `PlanningCoordinator`.
  - `Tests/` — `DomainTests`, `RecurrenceEngineTests`, `SchedulingEngineTests`.
- `docs/` — Architecture, domain model, and phase reports.
- `.github/workflows/swift-core.yml` — macOS and Linux CI for the packages.
- `.github/workflows/app.yml` — Builds the app and uses it in the simulator.

## Running Tests (macOS or Linux)

```bash
cd Packages/Core
swift build
swift test
```

> `Packages/Core` also builds and passes its tests on Linux with the swift.org toolchain (checked with Swift 6.2). The app needs macOS with Xcode to build. A Linux pass says nothing about iOS.