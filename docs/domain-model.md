# Domain Model

## Recurring Tasks vs. Routines

These are intentionally separate models:

- **Ordinary recurring tasks (`TaskItem.recurrenceRule`):** Repeat as actionable tasks in task lists or projects. Support priorities, deadlines, dependencies, attachments, and reminders.
- **Routines (`Routine`):** Dedicated habit/routine model with `completionHistory`, streak calculation via `RecurrenceEngine.currentStreak(for:asOf:)`, optional duration, and independent tracking outside project progress.

## Deadline Representation

`Deadline` is modeled as a **value object** embedded directly on `TaskItem` (`dueDate`, `isAllDay`, `isHard`).

- **Rationale:** Simplest representation with zero extra join or orphan-record risk while remaining cleanly distinct from `ScheduledWorkBlock` and `CalendarEventSnapshot`.
- **Migration implications:** In SwiftData, `Deadline` can be flattened into optional columns (`deadlineDueDate`, `deadlineIsAllDay`, `deadlineIsHard`) or stored as a `Codable` struct. If multiple deadlines per task are ever needed, migrating to a linked entity is straightforward via a `VersionedSchema` step.

## Attachments & Documents

Large binary files are **not** stored inside task or project records. `AttachmentReference` stores metadata (`fileName`, `mimeType`, `byteSize`, `sha256Checksum`) plus a `localRelativePath` or `externalURL` suitable for future import/export and backup bundles.

## Activity History

`ActivityLogEntry` records lightweight audit metadata (`entityType`, `entityID`, `action`, `summary`, `actor`, `timestamp`). It is attached to source entities by ID rather than implementing full event sourcing. Operations that should generate entries in Phase 2+: task/project creation, status changes, completion/archiving, dependency edits, approved AI/automation changes, and calendar sync conflicts.
