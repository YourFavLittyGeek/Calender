-- Proposed production schema. A design for review, tested by test_schema.py. Not used by the app.
--
-- Instants are INTEGER microseconds since 1970-01-01T00:00:00Z.
-- Columns ending in "At" are instants. Durations are INTEGER microseconds too.
-- Local days and times are TEXT, "2026-03-08" and "2026-03-08T23:59:00". They name a day, not an instant.
-- Foreign keys must be on for every connection. Links use NO ACTION, so nothing disappears as a side effect.
-- Only records that are meaningless alone (dependencies, occurrences, milestones) are deleted with their owner.

-- One row per deletion the user made. Everything deleted together shares it and is restored together.
CREATE TABLE trash (
    id BLOB PRIMARY KEY NOT NULL CHECK (length(id) = 16),
    entity TEXT NOT NULL CHECK (entity IN ('category', 'project', 'task', 'routine')),
    entityID BLOB NOT NULL,
    trashedAt INTEGER NOT NULL,
    -- 30 days
    purgeAfter INTEGER NOT NULL CHECK (purgeAfter = trashedAt + 2592000000000)
) STRICT;
CREATE INDEX trash_due ON trash(purgeAfter);

CREATE TABLE category (
    id BLOB PRIMARY KEY NOT NULL CHECK (length(id) = 16), version INTEGER NOT NULL CHECK (version >= 1),
    name TEXT NOT NULL CHECK (trim(name) <> ''), colorHex TEXT NOT NULL, iconName TEXT NOT NULL,
    isSystem INTEGER NOT NULL CHECK (isSystem IN (0, 1)), sortOrder INTEGER NOT NULL,
    createdAt INTEGER NOT NULL, updatedAt INTEGER NOT NULL,
    trashID BLOB REFERENCES trash(id)
) STRICT;

CREATE TABLE project (
    id BLOB PRIMARY KEY NOT NULL CHECK (length(id) = 16), version INTEGER NOT NULL CHECK (version >= 1),
    title TEXT NOT NULL CHECK (trim(title) <> ''), summary TEXT NOT NULL,
    categoryID BLOB REFERENCES category(id), colorHex TEXT NOT NULL,
    status TEXT NOT NULL, progressMethod TEXT NOT NULL, manualProgress REAL CHECK (manualProgress BETWEEN 0 AND 1),
    -- Decimal text, so amounts are exact.
    budgetAmount TEXT, currencyCode TEXT, isTemplate INTEGER NOT NULL CHECK (isTemplate IN (0, 1)),
    attachments TEXT NOT NULL CHECK (json_valid(attachments)),
    createdAt INTEGER NOT NULL, updatedAt INTEGER NOT NULL,
    trashID BLOB REFERENCES trash(id)
) STRICT;

CREATE TABLE milestone (
    id BLOB PRIMARY KEY NOT NULL CHECK (length(id) = 16), version INTEGER NOT NULL CHECK (version >= 1),
    projectID BLOB NOT NULL REFERENCES project(id) ON DELETE CASCADE, title TEXT NOT NULL CHECK (trim(title) <> ''),
    targetAt INTEGER, isCompleted INTEGER NOT NULL CHECK (isCompleted IN (0, 1)), sortOrder INTEGER NOT NULL,
    createdAt INTEGER NOT NULL, updatedAt INTEGER NOT NULL
) STRICT;
CREATE INDEX milestone_project ON milestone(projectID);

-- Three independent facts: done (status, completedAt), put away (archivedAt), deleted (trashID).
CREATE TABLE task (
    rowKey INTEGER PRIMARY KEY, id BLOB NOT NULL UNIQUE CHECK (length(id) = 16), version INTEGER NOT NULL CHECK (version >= 1),
    title TEXT NOT NULL CHECK (trim(title) <> ''), notes TEXT NOT NULL,
    -- Title and notes without case, accents or width differences.
    searchText TEXT NOT NULL,
    status TEXT NOT NULL CHECK (status IN ('todo', 'inProgress', 'completed')),
    priority INTEGER NOT NULL CHECK (priority BETWEEN 0 AND 3),
    categoryID BLOB REFERENCES category(id), projectID BLOB REFERENCES project(id),
    parentTaskID BLOB REFERENCES task(id) CHECK (parentTaskID <> id),
    dueAt INTEGER, dueDay TEXT CHECK (dueDay IS NULL OR date(dueDay) IS dueDay), dueIsHard INTEGER CHECK (dueIsHard IN (0, 1)),
    estimatedDuration INTEGER CHECK (estimatedDuration > 0),
    recurrenceRule TEXT CHECK (json_valid(recurrenceRule)), recurrenceStart TEXT CHECK (recurrenceStart IS NULL OR strftime('%Y-%m-%dT%H:%M:%S', recurrenceStart) IS recurrenceStart),
    -- An end written by Phase 1 or 1.2, kept as an instant until the user confirms its time zone.
    recurrenceLegacyEndAt INTEGER,
    attachments TEXT NOT NULL CHECK (json_valid(attachments)), sensitivity TEXT NOT NULL, sortOrder INTEGER NOT NULL,
    completedAt INTEGER CHECK (completedAt IS NULL OR status = 'completed'),
    archivedAt INTEGER,
    createdAt INTEGER NOT NULL, updatedAt INTEGER NOT NULL,
    trashID BLOB REFERENCES trash(id),
    CHECK (dueAt IS NULL OR dueDay IS NULL),
    CHECK ((dueIsHard IS NULL) = (dueAt IS NULL AND dueDay IS NULL))
) STRICT;
CREATE INDEX task_parent ON task(parentTaskID);
CREATE INDEX task_project ON task(projectID);
CREATE INDEX task_filter ON task(categoryID, status, sortOrder);
CREATE INDEX task_trash ON task(trashID) WHERE trashID IS NOT NULL;
CREATE INDEX task_open ON task(priority, dueAt, dueDay)
    WHERE status <> 'completed' AND archivedAt IS NULL AND trashID IS NULL;

CREATE TABLE taskDependency (
    id BLOB PRIMARY KEY NOT NULL CHECK (length(id) = 16),
    taskID BLOB NOT NULL REFERENCES task(id) ON DELETE CASCADE,
    dependsOnTaskID BLOB NOT NULL REFERENCES task(id) ON DELETE CASCADE CHECK (dependsOnTaskID <> taskID),
    createdAt INTEGER NOT NULL, UNIQUE (taskID, dependsOnTaskID)
) STRICT;
CREATE INDEX taskDependency_target ON taskDependency(dependsOnTaskID);

CREATE TABLE routine (
    id BLOB PRIMARY KEY NOT NULL CHECK (length(id) = 16), version INTEGER NOT NULL CHECK (version >= 1),
    title TEXT NOT NULL CHECK (trim(title) <> ''), notes TEXT NOT NULL, categoryID BLOB REFERENCES category(id),
    recurrenceRule TEXT NOT NULL CHECK (json_valid(recurrenceRule)), recurrenceLegacyEndAt INTEGER,
    estimatedDuration INTEGER CHECK (estimatedDuration > 0), start TEXT NOT NULL CHECK (start IS NULL OR strftime('%Y-%m-%dT%H:%M:%S', start) IS start),
    isActive INTEGER NOT NULL CHECK (isActive IN (0, 1)),
    createdAt INTEGER NOT NULL, updatedAt INTEGER NOT NULL,
    trashID BLOB REFERENCES trash(id)
) STRICT;

-- Completions from Phase 1, which recorded an instant and no day. Kept exactly as they were, in order.
CREATE TABLE routineLegacyCompletion (
    routineID BLOB NOT NULL REFERENCES routine(id) ON DELETE CASCADE, position INTEGER NOT NULL, completedAt INTEGER NOT NULL,
    PRIMARY KEY (routineID, position)
) STRICT, WITHOUT ROWID;

-- Two tables rather than one with two optional owners: the owner is then never empty and always checked.
CREATE TABLE taskOccurrence (
    taskID BLOB NOT NULL REFERENCES task(id) ON DELETE CASCADE,
    originalDay TEXT NOT NULL CHECK (date(originalDay) IS originalDay),
    id BLOB NOT NULL UNIQUE CHECK (length(id) = 16),
    kind TEXT NOT NULL CHECK (kind IN ('skipped', 'rescheduled', 'completed')),
    overrideStart TEXT CHECK (overrideStart IS NULL OR strftime('%Y-%m-%dT%H:%M:%S', overrideStart) IS overrideStart), completedAt INTEGER, note TEXT,
    PRIMARY KEY (taskID, originalDay), CHECK (kind <> 'rescheduled' OR overrideStart IS NOT NULL)
) STRICT, WITHOUT ROWID;

CREATE TABLE routineOccurrence (
    routineID BLOB NOT NULL REFERENCES routine(id) ON DELETE CASCADE,
    originalDay TEXT NOT NULL CHECK (date(originalDay) IS originalDay),
    id BLOB NOT NULL UNIQUE CHECK (length(id) = 16),
    kind TEXT NOT NULL CHECK (kind IN ('skipped', 'rescheduled', 'completed')),
    overrideStart TEXT CHECK (overrideStart IS NULL OR strftime('%Y-%m-%dT%H:%M:%S', overrideStart) IS overrideStart), completedAt INTEGER, note TEXT,
    PRIMARY KEY (routineID, originalDay), CHECK (kind <> 'rescheduled' OR overrideStart IS NOT NULL)
) STRICT, WITHOUT ROWID;

-- No foreign key: history must outlive what it describes. Summaries must not contain titles or notes, for the same reason.
CREATE TABLE activityLog (
    sequence INTEGER PRIMARY KEY AUTOINCREMENT, id BLOB NOT NULL UNIQUE CHECK (length(id) = 16),
    entity TEXT NOT NULL, entityID BLOB NOT NULL, action TEXT NOT NULL, actor TEXT NOT NULL, summary TEXT NOT NULL,
    occurredAt INTEGER NOT NULL
) STRICT;
CREATE INDEX activityLog_entity ON activityLog(entityID, sequence);

CREATE VIRTUAL TABLE taskSearch USING fts5(searchText, content='task', content_rowid='rowKey', tokenize='trigram case_sensitive 1');

-- Search index ---------------------------------------------------------------------------------------------------

CREATE TRIGGER task_search_insert AFTER INSERT ON task BEGIN
    INSERT INTO taskSearch(rowid, searchText) VALUES (NEW.rowKey, NEW.searchText);
END;
CREATE TRIGGER task_search_delete AFTER DELETE ON task BEGIN
    INSERT INTO taskSearch(taskSearch, rowid, searchText) VALUES ('delete', OLD.rowKey, OLD.searchText);
END;
CREATE TRIGGER task_search_update AFTER UPDATE OF searchText ON task WHEN OLD.searchText <> NEW.searchText BEGIN
    INSERT INTO taskSearch(taskSearch, rowid, searchText) VALUES ('delete', OLD.rowKey, OLD.searchText);
    INSERT INTO taskSearch(rowid, searchText) VALUES (NEW.rowKey, NEW.searchText);
END;

-- History can only grow ------------------------------------------------------------------------------------------

CREATE TRIGGER activityLog_no_update BEFORE UPDATE ON activityLog BEGIN SELECT RAISE(ABORT, 'historyIsAppendOnly'); END;
CREATE TRIGGER activityLog_no_delete BEFORE DELETE ON activityLog BEGIN SELECT RAISE(ABORT, 'historyIsAppendOnly'); END;
-- INSERT OR REPLACE would otherwise remove the old row without firing the delete trigger.
CREATE TRIGGER activityLog_no_replace BEFORE INSERT ON activityLog
    WHEN EXISTS (SELECT 1 FROM activityLog WHERE id = NEW.id OR sequence = NEW.sequence) BEGIN
    SELECT RAISE(ABORT, 'historyIsAppendOnly');
END;
CREATE TRIGGER activityLog_no_backfill AFTER INSERT ON activityLog
    WHEN NEW.sequence <> (SELECT max(sequence) FROM activityLog) BEGIN
    SELECT RAISE(ABORT, 'historyIsAppendOnly');
END;

-- Every edit moves the version on by one, identifiers never change, and only what is in Trash can be deleted --------

CREATE TRIGGER category_insert BEFORE INSERT ON category WHEN NEW.version <> 1 OR EXISTS (SELECT 1 FROM category WHERE id = NEW.id) BEGIN
    SELECT RAISE(ABORT, 'notANewRecord');
END;
CREATE TRIGGER category_version BEFORE UPDATE ON category WHEN NEW.version <> OLD.version + 1 OR NEW.id <> OLD.id BEGIN
    SELECT RAISE(ABORT, 'versionNotAdvanced');
END;
CREATE TRIGGER category_delete BEFORE DELETE ON category WHEN OLD.trashID IS NULL BEGIN SELECT RAISE(ABORT, 'notInTrash'); END;

CREATE TRIGGER project_insert BEFORE INSERT ON project WHEN NEW.version <> 1 OR EXISTS (SELECT 1 FROM project WHERE id = NEW.id) BEGIN
    SELECT RAISE(ABORT, 'notANewRecord');
END;
CREATE TRIGGER project_version BEFORE UPDATE ON project WHEN NEW.version <> OLD.version + 1 OR NEW.id <> OLD.id BEGIN
    SELECT RAISE(ABORT, 'versionNotAdvanced');
END;
CREATE TRIGGER project_delete BEFORE DELETE ON project WHEN OLD.trashID IS NULL BEGIN SELECT RAISE(ABORT, 'notInTrash'); END;

CREATE TRIGGER routine_insert BEFORE INSERT ON routine WHEN NEW.version <> 1 OR EXISTS (SELECT 1 FROM routine WHERE id = NEW.id) BEGIN
    SELECT RAISE(ABORT, 'notANewRecord');
END;
CREATE TRIGGER routine_version BEFORE UPDATE ON routine WHEN NEW.version <> OLD.version + 1 OR NEW.id <> OLD.id BEGIN
    SELECT RAISE(ABORT, 'versionNotAdvanced');
END;
CREATE TRIGGER routine_delete BEFORE DELETE ON routine WHEN OLD.trashID IS NULL BEGIN SELECT RAISE(ABORT, 'notInTrash'); END;

CREATE TRIGGER task_insert BEFORE INSERT ON task WHEN NEW.version <> 1 OR EXISTS (SELECT 1 FROM task WHERE id = NEW.id) BEGIN
    SELECT RAISE(ABORT, 'notANewRecord');
END;
CREATE TRIGGER task_version BEFORE UPDATE ON task WHEN NEW.version <> OLD.version + 1 OR NEW.id <> OLD.id BEGIN
    SELECT RAISE(ABORT, 'versionNotAdvanced');
END;
CREATE TRIGGER task_delete BEFORE DELETE ON task WHEN OLD.trashID IS NULL BEGIN SELECT RAISE(ABORT, 'notInTrash'); END;

CREATE TRIGGER milestone_version BEFORE UPDATE ON milestone WHEN NEW.version <> OLD.version + 1 OR NEW.id <> OLD.id BEGIN
    SELECT RAISE(ABORT, 'versionNotAdvanced');
END;

-- Hierarchy and dependencies -------------------------------------------------------------------------------------
-- These run inside the transaction that writes. Writers queue for one lock, so two of them cannot build a cycle together.

CREATE TRIGGER task_parent_insert AFTER INSERT ON task WHEN NEW.parentTaskID IS NOT NULL BEGIN
    SELECT RAISE(ABORT, 'parentCycle') WHERE EXISTS (
        WITH RECURSIVE above(id) AS (
            SELECT NEW.parentTaskID UNION SELECT t.parentTaskID FROM task t JOIN above a ON t.id = a.id WHERE t.parentTaskID IS NOT NULL)
        SELECT 1 FROM above WHERE id = NEW.id);
    SELECT RAISE(ABORT, 'dependencyWithinHierarchy') WHERE EXISTS (
        WITH RECURSIVE above(id) AS (
            SELECT NEW.parentTaskID UNION SELECT t.parentTaskID FROM task t JOIN above a ON t.id = a.id WHERE t.parentTaskID IS NOT NULL),
        below(id) AS (SELECT NEW.id UNION SELECT t.id FROM task t JOIN below b ON t.parentTaskID = b.id)
        SELECT 1 FROM below b JOIN taskDependency d ON d.taskID = b.id WHERE d.dependsOnTaskID IN (SELECT id FROM above)
        UNION ALL
        SELECT 1 FROM below b JOIN taskDependency d ON d.dependsOnTaskID = b.id WHERE d.taskID IN (SELECT id FROM above));
END;
CREATE TRIGGER task_parent_update AFTER UPDATE OF parentTaskID ON task
    WHEN NEW.parentTaskID IS NOT NULL AND NEW.parentTaskID IS NOT OLD.parentTaskID BEGIN
    SELECT RAISE(ABORT, 'parentCycle') WHERE EXISTS (
        WITH RECURSIVE above(id) AS (
            SELECT NEW.parentTaskID UNION SELECT t.parentTaskID FROM task t JOIN above a ON t.id = a.id WHERE t.parentTaskID IS NOT NULL)
        SELECT 1 FROM above WHERE id = NEW.id);
    SELECT RAISE(ABORT, 'dependencyWithinHierarchy') WHERE EXISTS (
        WITH RECURSIVE above(id) AS (
            SELECT NEW.parentTaskID UNION SELECT t.parentTaskID FROM task t JOIN above a ON t.id = a.id WHERE t.parentTaskID IS NOT NULL),
        below(id) AS (SELECT NEW.id UNION SELECT t.id FROM task t JOIN below b ON t.parentTaskID = b.id)
        SELECT 1 FROM below b JOIN taskDependency d ON d.taskID = b.id WHERE d.dependsOnTaskID IN (SELECT id FROM above)
        UNION ALL
        SELECT 1 FROM below b JOIN taskDependency d ON d.dependsOnTaskID = b.id WHERE d.taskID IN (SELECT id FROM above));
END;
CREATE TRIGGER taskDependency_insert AFTER INSERT ON taskDependency BEGIN
    SELECT RAISE(ABORT, 'dependencyCycle') WHERE EXISTS (
        WITH RECURSIVE needed(id) AS (
            SELECT NEW.dependsOnTaskID UNION SELECT d.dependsOnTaskID FROM taskDependency d JOIN needed n ON d.taskID = n.id)
        SELECT 1 FROM needed WHERE id = NEW.taskID);
    SELECT RAISE(ABORT, 'dependencyWithinHierarchy') WHERE EXISTS (
        WITH RECURSIVE above(id) AS (
            SELECT parentTaskID FROM task WHERE id = NEW.taskID UNION SELECT t.parentTaskID FROM task t JOIN above a ON t.id = a.id)
        SELECT 1 FROM above WHERE id = NEW.dependsOnTaskID);
    SELECT RAISE(ABORT, 'dependencyWithinHierarchy') WHERE EXISTS (
        WITH RECURSIVE above(id) AS (
            SELECT parentTaskID FROM task WHERE id = NEW.dependsOnTaskID UNION SELECT t.parentTaskID FROM task t JOIN above a ON t.id = a.id)
        SELECT 1 FROM above WHERE id = NEW.taskID);
END;
CREATE TRIGGER taskDependency_no_update BEFORE UPDATE ON taskDependency BEGIN SELECT RAISE(ABORT, 'dependencyIsFixed'); END;

-- Trash: nothing visible may sit inside something deleted ---------------------------------------------------------
-- So a tree goes into Trash from the leaves up and comes back from the root down, in one transaction.

CREATE TRIGGER task_live_insert AFTER INSERT ON task WHEN NEW.trashID IS NULL BEGIN
    SELECT RAISE(ABORT, 'liveInsideTrash')
    WHERE EXISTS (SELECT 1 FROM task WHERE id = NEW.parentTaskID AND trashID IS NOT NULL)
        OR EXISTS (SELECT 1 FROM project WHERE id = NEW.projectID AND trashID IS NOT NULL);
END;
CREATE TRIGGER task_live_update AFTER UPDATE OF trashID, parentTaskID, projectID ON task WHEN NEW.trashID IS NULL BEGIN
    SELECT RAISE(ABORT, 'liveInsideTrash')
    WHERE EXISTS (SELECT 1 FROM task WHERE id = NEW.parentTaskID AND trashID IS NOT NULL)
        OR EXISTS (SELECT 1 FROM project WHERE id = NEW.projectID AND trashID IS NOT NULL);
END;
CREATE TRIGGER task_trash_children AFTER UPDATE OF trashID ON task
    WHEN NEW.trashID IS NOT NULL AND EXISTS (SELECT 1 FROM task WHERE parentTaskID = NEW.id AND trashID IS NULL) BEGIN
    SELECT RAISE(ABORT, 'liveInsideTrash');
END;
CREATE TRIGGER project_trash_tasks AFTER UPDATE OF trashID ON project
    WHEN NEW.trashID IS NOT NULL AND EXISTS (SELECT 1 FROM task WHERE projectID = NEW.id AND trashID IS NULL) BEGIN
    SELECT RAISE(ABORT, 'liveInsideTrash');
END;
