# Tags (step 1, local)

Tasks carry free-form tags end to end: model, database, export/import,
backups, search/filter, capture and the task editor. No tag management
screen yet — that is a later UI step, and the paths it needs
(`AppModel.understood(..., tags:)`, `AppModel.add(_:tags:)`,
`AppModel.TaskEdits.tags`, `AppModel.allTags`, `AppModel.tasks(tagged:)`)
are already wired.

## Syntax decision: `+tag`

Capture already spends both obvious sigils: `#Project` and `@Area`.
A tag must not look like either, so tags are typed with a plus:

```
Buy milk +errands +home tomorrow
```

- Several tags per task; a repeat is consumed once (`+home +home` is one
  tag, and neither copy stays in the title).
- Removing a tag pill puts its words back in the title, like every part.
- `+3`, a lone `+`, and `a+b` are not tags and stay in the title.
- Unlike a project or area, a tag needs no existing record and is never
  "unknown": using it is creating it, and the last task to drop it
  removes it. There is no tag record to rename or delete yet.

## Canonical form

Tags are stored canonical, so equality, filtering and the database index
never disagree: lower case, no `+`, a letter first, then letters,
numbers, `-` or `_`, at most 40 characters, at most 20 per task
(`TaskItem.normalizedTag` / `normalizedTags`). `+Errands` and `errands`
are the same tag. A tag that cannot be canonical is refused with
`DomainError.invalidTag` — a save fails whole rather than silently
dropping the label.

## Where they live

- `TaskItem.tags: [String]`, in the task's JSON body like every other
  field. Encoded only when non-empty, so an untagged task keeps the
  exact bytes it had before tags; a body written before tags (no `tags`
  key) decodes with none, and a present-but-unreadable `tags` value
  still throws.
- GRDB migration **2** adds a `taskTag` index table (one row per tag on
  a task, foreign key to the task record, cascade on delete) so
  `TaskFilter.tags` is a lookup, not a body scan. The migration
  backfills from existing bodies by decoding each one: a body that
  cannot be read throws, the migration rolls back whole, and the old
  database is left exactly as it was — never an empty tag list invented
  for a task nobody could read. Every write rewrites the index rows in
  the same transaction as the body (`Writer`), and permanent deletion
  erases them with the rest of the task's text.
- Export/import and backups need no format change: tags ride inside the
  task record, import applies through the same writer (so the index is
  rebuilt), and restoring an older backup migrates it (step 3 backfills)
  before it replaces anything. Export stays version 1; an older build
  importing a tagged export would ignore the unknown `tags` key, which
  is the one silent-loss path left, on downgrade only.

## Finding them

- `TaskFilter.tags` — tasks carrying **all** of them (AND). A value that
  cannot be a tag matches nothing instead of widening the filter.
- `SearchFilter.tags` — same, and set it keeps only tasks.
- Core search matches tags bare (`errands`) and as typed (`+errands`).
- The Search surface shows one chip per tag in use (All + each `+tag`),
  filters current and archived tasks by it, and matches tags in the
  query. Task cards show `+tag` pills; the editor edits tags as one
  `+errands +home` line (`editor-tags`).

## Not in this step

Tag rename/merge/delete management, tag colours, tags on projects or
routines, and any Areas-flow change. Areas (`@Area`, categories) and
projects (`#Project`) are untouched.
