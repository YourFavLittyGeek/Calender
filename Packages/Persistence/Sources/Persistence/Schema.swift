import Foundation
import Application
import GRDB

/// The tables, as numbered steps. A step that has shipped never changes; new ones are added at the end.
///
/// A record is one row: its content as JSON, and next to it the values that lists filter and sort by. New optional
/// properties of a task or project therefore need no step at all — unless lists filter by them, as with tags
/// (step 3), which get an index table beside the JSON that stays the source of truth.
enum Schema {
    static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("1") { db in
            try db.execute(sql: """
                CREATE TABLE record (
                    kind TEXT NOT NULL,
                    id TEXT NOT NULL,
                    version INTEGER NOT NULL,
                    body TEXT NOT NULL,
                    -- 0 current, 1 archive, 2 Trash
                    place INTEGER NOT NULL CHECK (place IN (0, 1, 2)),
                    -- The order within every list of its kind
                    position REAL NOT NULL,
                    status TEXT,
                    categoryID TEXT,
                    projectID TEXT,
                    -- The parent of a task, the task of anything else, or what a reminder is about
                    taskID TEXT,
                    -- What a dependency waits for
                    otherID TEXT,
                    plannedDay TEXT,
                    startsAt REAL,
                    endsAt REAL,
                    PRIMARY KEY (kind, id)
                );
                CREATE INDEX record_list ON record(kind, place, position, id);
                CREATE INDEX record_category ON record(categoryID) WHERE categoryID IS NOT NULL;
                CREATE INDEX record_project ON record(projectID) WHERE projectID IS NOT NULL;
                CREATE INDEX record_task ON record(taskID) WHERE taskID IS NOT NULL;
                CREATE INDEX record_other ON record(otherID) WHERE otherID IS NOT NULL;
                CREATE INDEX record_time ON record(kind, startsAt) WHERE startsAt IS NOT NULL;

                -- What a record refers to. Nothing can refer to something that does not exist.
                CREATE TABLE reference (
                    kind TEXT NOT NULL,
                    id TEXT NOT NULL,
                    toKind TEXT NOT NULL,
                    toID TEXT NOT NULL,
                    PRIMARY KEY (kind, id, toKind, toID),
                    FOREIGN KEY (kind, id) REFERENCES record(kind, id) DEFERRABLE INITIALLY DEFERRED,
                    FOREIGN KEY (toKind, toID) REFERENCES record(kind, id) DEFERRABLE INITIALLY DEFERRED
                ) WITHOUT ROWID;
                CREATE INDEX reference_to ON reference(toKind, toID);

                -- Grows with every change and never goes back, so no version is used twice.
                CREATE TABLE counter (onlyRow INTEGER PRIMARY KEY CHECK (onlyRow = 1), version INTEGER NOT NULL);
                INSERT INTO counter VALUES (1, 0);

                CREATE TABLE history (
                    version INTEGER PRIMARY KEY NOT NULL,
                    id TEXT NOT NULL UNIQUE,
                    action TEXT NOT NULL,
                    summary TEXT,
                    actor TEXT NOT NULL,
                    date REAL NOT NULL,
                    undoes TEXT
                );
                CREATE INDEX history_date ON history(date);
                CREATE TABLE change (
                    version INTEGER NOT NULL REFERENCES history(version) ON DELETE CASCADE,
                    number INTEGER NOT NULL,
                    kind TEXT NOT NULL,
                    id TEXT NOT NULL,
                    bodyBefore TEXT,
                    bodyAfter TEXT,
                    stateBefore TEXT,
                    stateAfter TEXT,
                    isErased INTEGER NOT NULL,
                    PRIMARY KEY (version, number)
                ) WITHOUT ROWID;
                CREATE INDEX change_record ON change(kind, id, version);

                -- Both outlive the history, so that removing old entries brings neither an undo nor a double tap back.
                CREATE TABLE state (
                    kind TEXT NOT NULL, id TEXT NOT NULL, state TEXT, PRIMARY KEY (kind, id)
                ) WITHOUT ROWID;
                CREATE TABLE applied (id TEXT PRIMARY KEY NOT NULL) WITHOUT ROWID;

                CREATE TABLE proposal (
                    id TEXT PRIMARY KEY NOT NULL,
                    action TEXT NOT NULL,
                    reason TEXT NOT NULL,
                    origin TEXT NOT NULL,
                    createdAt REAL NOT NULL,
                    expiresAt REAL,
                    state TEXT NOT NULL CHECK (state IN ('waiting', 'approved', 'declined')),
                    historyEntry TEXT CHECK ((state = 'approved') = (historyEntry IS NOT NULL))
                );
                CREATE INDEX proposal_waiting ON proposal(createdAt, id) WHERE state = 'waiting';
                CREATE TABLE proposalEdit (
                    proposal TEXT NOT NULL REFERENCES proposal(id) ON DELETE CASCADE,
                    number INTEGER NOT NULL,
                    kind TEXT NOT NULL,
                    id TEXT NOT NULL,
                    body TEXT,
                    basedOn INTEGER,
                    PRIMARY KEY (proposal, number)
                ) WITHOUT ROWID;
                CREATE INDEX proposalEdit_record ON proposalEdit(kind, id);
                """)
        }
        // For a task, startsAt is `TaskItem.mattersFrom` and endsAt when it was completed.
        migrator.registerMigration("2") { db in
            try db.execute(sql: """
                UPDATE record SET
                    endsAt = CASE WHEN status = 'completed' THEN json_extract(body, '$.completedAt') END,
                    startsAt = CASE
                        WHEN status = 'completed' THEN NULL
                        WHEN json_type(body, '$.recurrenceRule') IS NOT NULL AND json_type(body, '$.recurrenceStart') IS NOT NULL
                            THEN -63114076800
                        ELSE nullif(min(
                            coalesce(json_extract(body, '$.deadline.dueDate'), 1e300),
                            coalesce(strftime('%s', json_extract(body, '$.deadline.dueDay')) - 978393600.0, 1e300),
                            coalesce(strftime('%s', plannedDay) - 978393600.0, 1e300)
                        ), 1e300)
                    END
                WHERE kind = 'task';
                CREATE INDEX record_completed ON record(endsAt) WHERE kind = 'task' AND endsAt IS NOT NULL;
                CREATE INDEX record_unorganized ON record(id) WHERE \(isUnorganized);
                """)
        }
        migrator.registerMigration("3") { db in
            // One row per tag on a task, so `TaskFilter.tags` is a lookup, not a scan of every body. The body
            // still holds the tags; this table is rebuilt from it on every write (see `Writer`).
            try db.execute(sql: """
                CREATE TABLE taskTag (
                    kind TEXT NOT NULL DEFAULT 'task' CHECK (kind = 'task'),
                    taskID TEXT NOT NULL,
                    tag TEXT NOT NULL,
                    PRIMARY KEY (taskID, tag),
                    FOREIGN KEY (kind, taskID) REFERENCES record(kind, id) ON DELETE CASCADE
                        DEFERRABLE INITIALLY DEFERRED
                ) WITHOUT ROWID;
                CREATE INDEX taskTag_tag ON taskTag(tag, taskID);
                """)
            // Backfill from the bodies that are already here. A body written before tags has no `tags` key and
            // decodes with none — that is the old data, faithfully. A body that cannot be read at all throws,
            // the migration is rolled back whole, and the old database is left exactly as it was: never an
            // empty tag list invented for a task nobody could read.
            let rows = try Row.fetchAll(db, sql: "SELECT id, body FROM record WHERE kind = 'task'")
            for row in rows {
                guard let id = UUID(uuidString: row["id"]) else { throw StorageError.damagedDatabase }
                guard case .task(let task) = try RecordBody.decode(row["body"], RecordID(.task, id)) else {
                    throw StorageError.unreadableRecord(RecordID(.task, id))
                }
                for tag in task.tags {
                    try db.execute(
                        sql: "INSERT INTO taskTag (taskID, tag) VALUES (?, ?)",
                        arguments: [id.uuidString, tag]
                    )
                }
            }
        }
        return migrator
    }

    /// `TaskItem.isUnorganized`. Part of step 2, so it cannot change either.
    private static let isUnorganized = """
        kind = 'task' AND place = 0 AND status <> 'completed' AND startsAt IS NULL \
        AND categoryID IS NULL AND projectID IS NULL AND taskID IS NULL
        """

    static let unorganizedTaskCount = """
        SELECT count(*) FROM record AS task INDEXED BY record_unorganized WHERE \(isUnorganized) AND NOT EXISTS (
            SELECT 1 FROM record AS block WHERE block.taskID = task.id AND block.kind = 'workBlock' AND block.place = 0
        )
        """
}
