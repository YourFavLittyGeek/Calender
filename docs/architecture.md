# Architecture

## Overview

`Calender` (temporary name) is a local-first, single-user productivity application targeting **iOS 18 / iPadOS 18 / macOS 15** using **Swift 6.0**, **SwiftUI**, and a local SQLite database through GRDB, behind one repository protocol.

## Module Boundaries

- **Domain:** Value types, local-time types, schedule history (`RepeatingItem`, `RecurrenceSchedule`), validation, `DependencyValidator`, `TaskHierarchyValidator`, and `ProjectProgressCalculator`. Imports only Foundation, with no UI, persistence, or network dependencies.
- **RecurrenceEngine:** `OccurrenceSequence` computes the days a rule produces directly by index. `Timeline` decides which schedule version applies to a day or a record, and how much of its series' limit each version has left, using `LimitCount`. `RecurrenceEngine` applies end dates, pauses, moves, skips and completions, converts local times to instants, and calculates streaks. It also reports series progress, previews a change, and prepares corrections of the past (`proposeCorrection`) for confirmation.
- **SchedulingEngine:** Computes weekday working-hour windows, merges busy intervals, suggests available slots without mutating state, and detects overlaps.
- **Application:** How the app reads and changes data ([contracts](c2-contracts.md)): `PlanningRepository`, change sets, history, undo and proposals, with `StoreRules` for every database. `PlanningActions` holds [everything one can do](c3-lifecycle.md). `PlanningLists` and `EntryParser` are [what screens show and what typing means](c4-lists-and-entry.md). Also `PlanningCoordinator`, which suggests times and turns an accepted one into a change set.
- **InMemoryStore:** A `PlanningRepository` for tests and previews. Not storage.
- **Persistence** (`Packages/Persistence`): The [real database](s1-storage.md), backups, export and import. The only place that knows GRDB.

All of them import only Foundation. CI builds and tests them on Linux as well as macOS, which enforces this.

## Platforms

**The first release is for iPhone only**, see the [platform strategy](PRODUCT_PLATFORM_STRATEGY.md). This replaces the three platforms named in the overview. The package still lists macOS 15 so that the core's tests can run on a Mac.

## Calendar Architecture Distinction

The architecture strictly separates four concepts:

1. **Apple EventKit access** (`CalendarProviderKind.appleEventKit`): Reads/writes calendars configured on the Apple device, including Google calendars already synced via system Settings where permissions allow.
2. **Independent Google OAuth access** (`CalendarProviderKind.googleOAuth`): Optional direct Google Calendar API integration planned after EventKit. Capabilities (ETags, webhooks/push, rate limits) differ from EventKit and will use a dedicated adapter.
3. **Local scheduled work blocks** (`ScheduledWorkBlock`): Planned execution time for tasks/projects stored locally.
4. **External calendar events** (`CalendarEventSnapshot` / future `CalendarEvent`): Events owned by an external calendar provider, tracked with explicit sync state and conflict markers. All-day events are local days, not instants.

## Optional CloudKit Synchronization

The initial release operates fully offline and locally with no mandatory cloud account. All core entities carry stable `UUID` identifiers, `createdAt`/`updatedAt` timestamps, and optional `deletedAt` soft-deletion markers to support future optional CloudKit sync.

## AI & Automation Boundary (Future Phase)

Future AI and automation services will operate behind protocols and always return proposed changes for explicit user approval. `SensitivityLevel` on tasks allows excluding sensitive items from cloud AI providers.
