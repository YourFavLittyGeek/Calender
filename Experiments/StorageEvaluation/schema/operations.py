"""Reference versions of the operations the proposed schema needs. They define behavior; the app would use Swift."""
import uuid
from datetime import timedelta

DAY = 86_400_000_000  # microseconds
TRASH_PERIOD = 30 * DAY


def new_id():
    return uuid.uuid4().bytes


def log(db, entity, entity_id, action, now, summary=""):
    db.execute("INSERT INTO activityLog(id, entity, entityID, action, actor, summary, occurredAt) VALUES (?, ?, ?, ?, 'user', ?, ?)",
               (new_id(), entity, entity_id, action, summary, now))


def _new_batch(db, entity, entity_id, now):
    batch = new_id()
    db.execute("INSERT INTO trash VALUES (?, ?, ?, ?, ?)", (batch, entity, entity_id, now, now + TRASH_PERIOD))
    return batch


def _trash_tasks(db, batch, roots_sql, parameters, now):
    """Leaves first. Tasks that are already in Trash keep their own batch and date."""
    rows = db.execute(f"""
        WITH RECURSIVE tree(id, depth) AS (
            SELECT id, 0 FROM task WHERE {roots_sql}
            UNION SELECT t.id, tree.depth + 1 FROM task t JOIN tree ON t.parentTaskID = tree.id)
        SELECT tree.id, max(depth) FROM tree JOIN task USING (id) WHERE trashID IS NULL GROUP BY tree.id ORDER BY 2 DESC""", parameters).fetchall()
    for (task, _) in rows:
        db.execute("UPDATE task SET trashID = ?, updatedAt = ?, version = version + 1 WHERE id = ?", (batch, now, task))
    return len(rows)


def trash_task(db, task, now):
    batch = _new_batch(db, "task", task, now)
    count = _trash_tasks(db, batch, "id = ?", (task,), now)
    log(db, "task", task, "trashed", now, f"{count} tasks")
    return batch


def trash_project(db, project, now):
    batch = _new_batch(db, "project", project, now)
    count = _trash_tasks(db, batch, "projectID = ?", (project,), now)
    db.execute("UPDATE project SET trashID = ?, updatedAt = ?, version = version + 1 WHERE id = ?", (batch, now, project))
    log(db, "project", project, "trashed", now, f"{count} tasks")
    return batch


def restore(db, batch, now):
    """Brings back exactly what was deleted together. A task whose parent or project is still in Trash returns without it."""
    entity, entity_id = db.execute("SELECT entity, entityID FROM trash WHERE id = ?", (batch,)).fetchone()
    for table in ("category", "project", "routine"):
        db.execute(f"UPDATE {table} SET trashID = NULL, updatedAt = ?, version = version + 1 WHERE trashID = ?", (now, batch))
    rows = db.execute("""
        WITH RECURSIVE tree(id, depth) AS (
            SELECT t.id, 0 FROM task t LEFT JOIN task p ON p.id = t.parentTaskID WHERE t.trashID = :b AND p.trashID IS NOT :b
            UNION SELECT t.id, tree.depth + 1 FROM task t JOIN tree ON t.parentTaskID = tree.id WHERE t.trashID = :b)
        SELECT id FROM tree ORDER BY depth""", {"b": batch}).fetchall()
    for (task,) in rows:
        db.execute("""UPDATE task SET trashID = NULL, updatedAt = ?, version = version + 1,
                parentTaskID = (SELECT p.id FROM task p WHERE p.id = task.parentTaskID AND p.trashID IS NULL),
                projectID = (SELECT p.id FROM project p WHERE p.id = task.projectID AND p.trashID IS NULL)
            WHERE id = ?""", (now, task))
    db.execute("DELETE FROM trash WHERE id = ?", (batch,))
    log(db, entity, entity_id, "restored", now, f"{len(rows)} tasks")


def purge(db, now, batches=None):
    """Deletes for good what has been in Trash for 30 days, or the given batches when the user empties it."""
    if batches is None:
        batches = [b for (b,) in db.execute("SELECT id FROM trash WHERE purgeAfter <= ? ORDER BY purgeAfter", (now,))]
    for batch in batches:
        entity, entity_id = db.execute("SELECT entity, entityID FROM trash WHERE id = ?", (batch,)).fetchone()
        # Whatever is left behind lets go of what is about to disappear.
        for table, column, target in [("task", "parentTaskID", "task"), ("task", "projectID", "project"), ("task", "categoryID", "category"),
                                      ("project", "categoryID", "category"), ("routine", "categoryID", "category")]:
            db.execute(f"""UPDATE {table} SET {column} = NULL, version = version + 1
                WHERE trashID IS NOT :b AND {column} IN (SELECT id FROM {target} WHERE trashID = :b)""", {"b": batch})
        for table in ("task", "project", "routine", "category"):
            db.execute(f"DELETE FROM {table} WHERE trashID = ?", (batch,))
        db.execute("DELETE FROM trash WHERE id = ?", (batch,))
        log(db, entity, entity_id, "purged", now)
    return len(batches)


def backups_to_keep(times):
    """The newest backup of each of the last 7 days that have one, and of each of the last 4 weeks before those days.

    Counts days that have a backup, not calendar days, so not using the app for a month deletes nothing.
    """
    newest_of_day = {}
    for time in sorted(times):
        newest_of_day[time.date()] = time
    daily = sorted(newest_of_day)[-7:]
    newest_of_week = {}
    for day in sorted(newest_of_day):
        if daily and day < daily[0]:
            newest_of_week[day - timedelta(days=day.weekday())] = newest_of_day[day]
    return {newest_of_day[day] for day in daily} | {newest_of_week[week] for week in sorted(newest_of_week)[-4:]}
