import Foundation
import Domain
import EvalSupport
import GRDB

enum Migrations {
    static func migrator(legacyTimeZone: TimeZone?) -> DatabaseMigrator {
        var migrator = DatabaseMigrator()

        // Version 1: deadlines and occurrence records are JSON inside their owner.
        migrator.registerMigration("v1") { db in
            try db.execute(sql: """
                CREATE TABLE category (
                    id BLOB PRIMARY KEY NOT NULL, version INTEGER NOT NULL, name TEXT NOT NULL CHECK (trim(name) <> ''),
                    colorHex TEXT NOT NULL, iconName TEXT NOT NULL, isSystem INTEGER NOT NULL, sortOrder INTEGER NOT NULL,
                    createdAt REAL NOT NULL, updatedAt REAL NOT NULL, deletedAt REAL);
                CREATE TABLE project (
                    id BLOB PRIMARY KEY NOT NULL, version INTEGER NOT NULL, title TEXT NOT NULL CHECK (trim(title) <> ''),
                    summary TEXT NOT NULL, categoryID BLOB REFERENCES category(id), colorHex TEXT NOT NULL,
                    status TEXT NOT NULL, progressMethod TEXT NOT NULL, manualProgress REAL CHECK (manualProgress BETWEEN 0 AND 1),
                    budgetAmount TEXT, currencyCode TEXT, isTemplate INTEGER NOT NULL, attachments TEXT NOT NULL,
                    createdAt REAL NOT NULL, updatedAt REAL NOT NULL, deletedAt REAL);
                CREATE TABLE task (
                    rowKey INTEGER PRIMARY KEY, id BLOB NOT NULL UNIQUE, version INTEGER NOT NULL,
                    title TEXT NOT NULL CHECK (trim(title) <> ''), notes TEXT NOT NULL, searchText TEXT NOT NULL,
                    status TEXT NOT NULL CHECK (status IN ('todo', 'inProgress', 'completed')),
                    priority INTEGER NOT NULL CHECK (priority BETWEEN 0 AND 3),
                    categoryID BLOB REFERENCES category(id), projectID BLOB REFERENCES project(id),
                    parentTaskID BLOB REFERENCES task(id) ON DELETE CASCADE CHECK (parentTaskID <> id),
                    deadlineJSON TEXT, estimatedDuration REAL CHECK (estimatedDuration > 0),
                    recurrenceRule TEXT, recurrenceStart TEXT, exceptionsJSON TEXT NOT NULL,
                    attachments TEXT NOT NULL, sensitivity TEXT NOT NULL, sortOrder INTEGER NOT NULL,
                    completedAt REAL, archivedAt REAL, createdAt REAL NOT NULL, updatedAt REAL NOT NULL, deletedAt REAL);
                CREATE INDEX task_parent ON task(parentTaskID);
                CREATE INDEX task_project ON task(projectID);
                CREATE TABLE taskDependency (
                    id BLOB PRIMARY KEY NOT NULL, taskID BLOB NOT NULL REFERENCES task(id) ON DELETE CASCADE,
                    dependsOnTaskID BLOB NOT NULL REFERENCES task(id) ON DELETE CASCADE CHECK (dependsOnTaskID <> taskID),
                    createdAt REAL NOT NULL, UNIQUE (taskID, dependsOnTaskID));
                CREATE INDEX taskDependency_target ON taskDependency(dependsOnTaskID);
                CREATE TABLE routine (
                    id BLOB PRIMARY KEY NOT NULL, version INTEGER NOT NULL, title TEXT NOT NULL CHECK (trim(title) <> ''),
                    notes TEXT NOT NULL, categoryID BLOB REFERENCES category(id), recurrenceRule TEXT NOT NULL,
                    estimatedDuration REAL CHECK (estimatedDuration > 0), start TEXT NOT NULL, isActive INTEGER NOT NULL,
                    completionHistory TEXT NOT NULL, exceptionsJSON TEXT NOT NULL,
                    createdAt REAL NOT NULL, updatedAt REAL NOT NULL, deletedAt REAL);
                """)
        }

        // Version 2: add the new forms next to the old ones and fill them.
        migrator.registerMigration("v2") { db in
            try db.execute(sql: """
                ALTER TABLE task ADD COLUMN deadlineAt REAL;
                ALTER TABLE task ADD COLUMN deadlineDay TEXT CHECK (deadlineDay IS NULL OR deadlineAt IS NULL);
                ALTER TABLE task ADD COLUMN deadlineIsHard INTEGER;
                CREATE TABLE occurrence (
                    id BLOB PRIMARY KEY NOT NULL, taskID BLOB REFERENCES task(id) ON DELETE CASCADE,
                    routineID BLOB REFERENCES routine(id) ON DELETE CASCADE, originalDay TEXT NOT NULL,
                    kind TEXT NOT NULL CHECK (kind IN ('skipped', 'rescheduled', 'completed')),
                    overrideStart TEXT, completedAt REAL, note TEXT,
                    CHECK ((taskID IS NULL) <> (routineID IS NULL)), CHECK (kind <> 'rescheduled' OR overrideStart IS NOT NULL),
                    UNIQUE (taskID, originalDay), UNIQUE (routineID, originalDay));
                """)
            let deadlines = try GRDB.Row.fetchCursor(db, sql: "SELECT rowKey, deadlineJSON FROM task WHERE deadlineJSON IS NOT NULL")
            let update = try db.makeStatement(sql: "UPDATE task SET deadlineAt = ?, deadlineDay = ?, deadlineIsHard = ? WHERE rowKey = ?")
            while let row = try deadlines.next() {
                try Failpoint.hit("migrate")
                let deadline = try Stored.decodeLegacy(Deadline.self, row["deadlineJSON"], timeZone: legacyTimeZone)
                var instant: Double?, day: String?
                switch deadline.due {
                case .moment(let date): instant = date.timeIntervalSinceReferenceDate
                case .day(let value): day = value.description
                }
                try update.execute(arguments: [instant, day, deadline.isHard, row["rowKey"] as Int64])
            }
            for (table, isTask) in [("task", true), ("routine", false)] {
                let owners = try GRDB.Row.fetchCursor(db, sql: "SELECT exceptionsJSON FROM \(table) WHERE exceptionsJSON <> '[]'")
                while let row = try owners.next() {
                    for record in try Stored.decodeLegacy([RecurrenceException].self, row["exceptionsJSON"], timeZone: legacyTimeZone) {
                        try Failpoint.hit("migrate")
                        try OccurrenceRow(record, ownerIsTask: isTask).insert(db)
                    }
                }
            }
        }

        // Version 3: remove the old forms, and add the indexes and full-text search used by the app.
        migrator.registerMigration("v3") { db in
            try db.execute(sql: """
                ALTER TABLE task DROP COLUMN deadlineJSON;
                ALTER TABLE task DROP COLUMN exceptionsJSON;
                ALTER TABLE routine DROP COLUMN exceptionsJSON;
                CREATE INDEX task_open ON task(priority, deadlineAt, deadlineDay)
                    WHERE status <> 'completed' AND archivedAt IS NULL AND deletedAt IS NULL;
                CREATE INDEX task_filter ON task(categoryID, status, sortOrder);
                CREATE VIRTUAL TABLE taskSearch USING fts5(
                    searchText, content='task', content_rowid='rowKey', tokenize='trigram case_sensitive 1');
                INSERT INTO taskSearch(taskSearch) VALUES ('rebuild');
                CREATE TRIGGER task_search_insert AFTER INSERT ON task BEGIN
                    INSERT INTO taskSearch(rowid, searchText) VALUES (new.rowKey, new.searchText);
                END;
                CREATE TRIGGER task_search_delete AFTER DELETE ON task BEGIN
                    INSERT INTO taskSearch(taskSearch, rowid, searchText) VALUES ('delete', old.rowKey, old.searchText);
                END;
                CREATE TRIGGER task_search_update AFTER UPDATE OF searchText ON task WHEN old.searchText <> new.searchText BEGIN
                    INSERT INTO taskSearch(taskSearch, rowid, searchText) VALUES ('delete', old.rowKey, old.searchText);
                    INSERT INTO taskSearch(rowid, searchText) VALUES (new.rowKey, new.searchText);
                END;
                """)
            try Failpoint.hit("migrate-end")
        }
        return migrator
    }
}
