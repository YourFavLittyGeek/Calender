"""Tests for proposed.sql. Run: python3 test_schema.py. Needs only Python and its built-in SQLite, 3.37 or later."""
import os, random, sqlite3, tempfile, threading, time, unittest
from datetime import datetime, timedelta
import operations as op

SQL = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "proposed.sql"), encoding="utf-8").read()
NOW = 1_781_527_500_000_000


def connect(path, timeout=5):
    db = sqlite3.connect(path, isolation_level=None, timeout=timeout, check_same_thread=False)
    db.execute("PRAGMA foreign_keys = ON")
    return db


class SchemaTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.path = os.path.join(self.directory.name, "store.sqlite")
        self.db = connect(self.path)
        self.db.execute("PRAGMA journal_mode = WAL")
        self.db.executescript(SQL)

    def tearDown(self):
        self.assertEqual(self.db.execute("PRAGMA foreign_key_check").fetchall(), [])
        self.assertEqual(self.db.execute("PRAGMA integrity_check").fetchone()[0], "ok")
        self.db.execute("INSERT INTO taskSearch(taskSearch, rank) VALUES ('integrity-check', 1)")
        self.db.close()
        self.directory.cleanup()

    # Helpers

    def task(self, parent=None, project=None, db=None, **values):
        row = dict(id=op.new_id(), version=1, title="Task", notes="", searchText="task\n", status="todo", priority=1, parentTaskID=parent,
                   projectID=project, attachments="[]", sensitivity="standard", sortOrder=0, createdAt=NOW, updatedAt=NOW, **values)
        (db or self.db).execute(f"INSERT INTO task({', '.join(row)}) VALUES ({', '.join('?' * len(row))})", list(row.values()))
        return row["id"]

    def project(self):
        id = op.new_id()
        self.db.execute("""INSERT INTO project(id, version, title, summary, colorHex, status, progressMethod, isTemplate, attachments, createdAt, updatedAt)
            VALUES (?, 1, 'Project', '', '#000000', 'active', 'manual', 0, '[]', ?, ?)""", (id, NOW, NOW))
        return id

    def routine(self):
        id = op.new_id()
        self.db.execute("""INSERT INTO routine(id, version, title, notes, recurrenceRule, start, isActive, createdAt, updatedAt)
            VALUES (?, 1, 'Routine', '', '{}', '2026-03-08T02:30:00', 1, ?, ?)""", (id, NOW, NOW))
        return id

    def category(self):
        id = op.new_id()
        self.db.execute("INSERT INTO category VALUES (?, 1, 'Category', '#000000', 'tag', 0, 0, ?, ?, NULL)", (id, NOW, NOW))
        return id

    def depend(self, task, other, db=None):
        (db or self.db).execute("INSERT INTO taskDependency VALUES (?, ?, ?, ?)", (op.new_id(), task, other, NOW))

    def move(self, task, parent, db=None):
        (db or self.db).execute("UPDATE task SET parentTaskID = ?, version = version + 1 WHERE id = ?", (parent, task))

    def refused(self, message, sql, *parameters):
        with self.assertRaises(sqlite3.IntegrityError) as caught:
            sql(*parameters) if callable(sql) else self.db.execute(sql, parameters)
        self.assertIn(message, str(caught.exception))

    def one(self, sql, *parameters):
        return self.db.execute(sql, parameters).fetchone()[0]

    def transaction(self, body, *arguments):
        self.db.execute("BEGIN IMMEDIATE")
        try:
            result = body(self.db, *arguments)
            self.db.execute("COMMIT")
            return result
        except Exception:
            self.db.execute("ROLLBACK")
            raise

    # State and types

    def test_done_archived_and_deleted_are_independent(self):
        for done in (None, NOW):
            for archived in (None, NOW):
                id = self.task(archivedAt=archived)
                if done:
                    self.db.execute("UPDATE task SET status = 'completed', completedAt = ?, version = 2 WHERE id = ?", (done, id))
                before = self.db.execute("SELECT status, completedAt, archivedAt FROM task WHERE id = ?", (id,)).fetchone()
                batch = self.transaction(op.trash_task, id, NOW)
                self.assertEqual(self.db.execute("SELECT status, completedAt, archivedAt FROM task WHERE id = ?", (id,)).fetchone(), before)
                self.transaction(op.restore, batch, NOW + 1)
                self.assertEqual(self.db.execute("SELECT status, completedAt, archivedAt FROM task WHERE id = ?", (id,)).fetchone(), before)

    def test_instants_are_integers_and_local_days_are_real_days(self):
        self.refused("cannot store REAL", lambda: self.task(archivedAt=1.5))
        self.refused("cannot store TEXT", lambda: self.task(archivedAt="2026-01-01"))
        for bad in ("2026-02-30", "2026-2-3", "20260203", "", "now"):
            with self.assertRaises(sqlite3.Error, msg=bad):
                self.task(dueDay=bad, dueIsHard=1)
        self.refused("CHECK", lambda: self.task(dueDay="2026-02-03", dueAt=NOW, dueIsHard=1))
        self.task(dueDay="2028-02-29", dueIsHard=1)

    def test_version_must_advance_by_one(self):
        id = self.task()
        self.refused("versionNotAdvanced", "UPDATE task SET title = 'x' WHERE id = ?", id)
        self.refused("versionNotAdvanced", "UPDATE task SET title = 'x', version = 5 WHERE id = ?", id)
        self.refused("versionNotAdvanced", "UPDATE task SET id = ?, version = 2 WHERE id = ?", op.new_id(), id)
        first = self.db.execute("UPDATE task SET title = 'a', version = 2 WHERE id = ? AND version = 1", (id,)).rowcount
        second = self.db.execute("UPDATE task SET title = 'b', version = 2 WHERE id = ? AND version = 1", (id,)).rowcount
        self.assertEqual((first, second), (1, 0))

    def test_replace_cannot_overwrite_a_record(self):
        id = self.task()
        self.refused("notANewRecord", """INSERT OR REPLACE INTO task(id, version, title, notes, searchText, status, priority, attachments, sensitivity,
            sortOrder, createdAt, updatedAt) VALUES (?, 1, 'x', '', '', 'todo', 0, '[]', 'standard', 0, 0, 0)""", id)

    def test_same_rules_for_every_kind_of_record(self):
        for table, create, column in (("category", self.category, "name"), ("project", self.project, "title"), ("routine", self.routine, "title")):
            id = create()
            self.refused("versionNotAdvanced", f"UPDATE {table} SET {column} = 'x' WHERE id = ?", id)
            self.refused("notInTrash", f"DELETE FROM {table} WHERE id = ?", id)
            columns = [c[1] for c in self.db.execute(f"PRAGMA table_info({table})")]
            values = ", ".join("'x'" if c == column else c for c in columns)
            self.refused("notANewRecord", f"INSERT OR REPLACE INTO {table} SELECT {values} FROM {table} WHERE id = ?", id)
            self.assertNotEqual(self.one(f"SELECT {column} FROM {table} WHERE id = ?", id), "x")
        self.db.execute("INSERT INTO milestone VALUES (?, 1, ?, 'M', NULL, 0, 0, 0, 0)", (op.new_id(), self.project()))
        self.refused("versionNotAdvanced", "UPDATE milestone SET title = 'x'")

    def test_search_follows_edits(self):
        id = self.task()
        found = lambda text: self.one("SELECT count(*) FROM taskSearch WHERE taskSearch MATCH ?", text)
        self.db.execute("UPDATE task SET searchText = 'budget', version = 2 WHERE id = ?", (id,))
        self.assertEqual((found("task"), found("budget")), (0, 1))

    # Occurrences

    def test_occurrence_owner_is_always_checked(self):
        task, routine = self.task(), self.routine()
        for table, owner, other in (("taskOccurrence", task, routine), ("routineOccurrence", routine, task)):
            add = f"INSERT INTO {table} VALUES (?, ?, ?, ?, ?, NULL, NULL)"
            self.db.execute(add, (owner, "2026-03-08", op.new_id(), "completed", None))
            self.refused("UNIQUE", add, owner, "2026-03-08", op.new_id(), "skipped", None)
            self.refused("FOREIGN KEY", add, other, "2026-03-08", op.new_id(), "skipped", None)
            self.refused("NOT NULL", add, None, "2026-03-08", op.new_id(), "skipped", None)
            self.refused("CHECK", add, owner, "2026-03-09", op.new_id(), "rescheduled", None)
            self.refused("CHECK", add, owner, "2026-02-30", op.new_id(), "skipped", None)
            self.db.execute(add, (owner, "2026-03-09", op.new_id(), "rescheduled", "2026-03-10T02:30:00"))

    # History

    def test_history_is_append_only(self):
        for n in range(3):
            op.log(self.db, "task", op.new_id(), "created", NOW + n)
        before = self.db.execute("SELECT * FROM activityLog").fetchall()
        row = list(before[1])
        for attack in ("UPDATE activityLog SET action = 'x'", "DELETE FROM activityLog", "DELETE FROM activityLog WHERE sequence = 3",
                       "UPDATE OR REPLACE activityLog SET sequence = 1 WHERE sequence = 2"):
            self.refused("historyIsAppendOnly", attack)
        for change in ({0: 1}, {0: None}, {1: op.new_id()}, {0: -5, 1: op.new_id()}):
            values = [change.get(i, v) for i, v in enumerate(row)]
            self.refused("historyIsAppendOnly", f"INSERT OR REPLACE INTO activityLog VALUES ({','.join('?' * 8)})", *values)
        self.assertEqual(self.db.execute("SELECT * FROM activityLog").fetchall(), before)

    def test_history_survives_purge_and_rolls_back_with_its_change(self):
        id = self.task()
        self.transaction(op.trash_task, id, NOW)
        self.transaction(op.purge, NOW + op.TRASH_PERIOD)
        self.assertEqual([a for (a,) in self.db.execute("SELECT action FROM activityLog WHERE entityID = ?", (id,))], ["trashed", "purged"])
        other = self.task()
        self.db.execute("BEGIN IMMEDIATE")
        op.trash_task(self.db, other, NOW)
        self.db.execute("ROLLBACK")
        self.assertEqual(self.one("SELECT count(*) FROM activityLog WHERE entityID = ?", other), 0)

    # Hierarchy and dependencies

    def test_cycles_are_refused(self):
        a = self.task(); b = self.task(a); c = self.task(b)
        self.refused("parentCycle", self.move, a, c)
        self.refused("CHECK", self.move, a, a)
        x, y, z = self.task(), self.task(), self.task()
        self.depend(x, y); self.depend(y, z)
        self.refused("dependencyCycle", self.depend, z, x)
        self.refused("CHECK", self.depend, x, x)
        self.refused("UNIQUE", self.depend, x, y)
        self.refused("dependencyIsFixed", "UPDATE taskDependency SET taskID = ? WHERE taskID = ?", z, x)
        self.refused("dependencyWithinHierarchy", self.depend, c, a)
        self.refused("dependencyWithinHierarchy", self.depend, a, c)
        # Moving a whole tree also checks the tasks inside it, in both directions.
        self.depend(c, x)
        self.refused("dependencyWithinHierarchy", self.move, a, x)
        self.depend(z, b)
        self.refused("dependencyWithinHierarchy", self.move, b, z)

    def test_import_in_any_order_still_finds_cycles(self):
        self.db.execute("BEGIN IMMEDIATE")
        self.db.execute("PRAGMA defer_foreign_keys = ON")
        a, b, c = op.new_id(), op.new_id(), op.new_id()
        def add(id, parent):
            self.db.execute("""INSERT INTO task(id, version, title, notes, searchText, status, priority, parentTaskID, attachments, sensitivity, sortOrder,
                createdAt, updatedAt) VALUES (?, 1, 'x', '', '', 'todo', 0, ?, '[]', 'standard', 0, 0, 0)""", (id, parent))
        add(a, b); add(b, c)
        self.refused("parentCycle", add, c, a)
        add(c, None)
        self.db.execute("COMMIT")

    def test_random_edits_agree_with_a_model(self):
        """2,000 random moves and dependencies, compared with a simple independent check of each rule."""
        generator = random.Random(5)
        ids = [self.task() for _ in range(25)]
        parent, needs = {}, set()
        def above(t):
            found = []
            while t in parent: t = parent[t]; found.append(t)
            return found
        def reaches(start, goal):
            seen, stack = set(), [start]
            while stack:
                t = stack.pop()
                if t == goal: return True
                if t not in seen: seen.add(t); stack += [b for (a, b) in needs if a == t]
            return False
        accepted = refused = 0
        for _ in range(2_000):
            a, b = generator.sample(ids, 2)
            kind = generator.choice(["move", "move", "root", "add", "remove"])
            if kind == "root":
                self.move(a, None); parent.pop(a, None); continue
            if kind == "remove":
                self.db.execute("DELETE FROM taskDependency WHERE taskID = ? AND dependsOnTaskID = ?", (a, b)); needs.discard((a, b)); continue
            if kind == "move":
                old = parent.get(a)
                valid = a != b and a not in above(b)
                if valid:
                    parent[a] = b
                    valid = not any(x in above(y) or y in above(x) for x, y in needs)
                    if not valid:
                        parent.pop(a) if old is None else parent.__setitem__(a, old)
                action = lambda: self.move(a, b)
            else:
                valid = (a, b) not in needs and not reaches(b, a) and a not in above(b) and b not in above(a)
                if valid: needs.add((a, b))
                action = lambda: self.depend(a, b)
            try:
                action(); worked = True
            except sqlite3.IntegrityError:
                worked = False
            self.assertEqual(worked, valid, kind)
            accepted += worked; refused += not worked
        self.assertGreater(accepted, 200); self.assertGreater(refused, 200)

    def test_two_connections_cannot_build_a_cycle_together(self):
        for first, second, message in (
            (lambda d, a, b: self.move(a, b, d), lambda d, a, b: self.move(b, a, d), "parentCycle"),
            (lambda d, a, b: self.depend(a, b, d), lambda d, a, b: self.depend(b, a, d), "dependencyCycle"),
            (lambda d, a, b: self.depend(a, b, d), lambda d, a, b: self.move(a, b, d), "dependencyWithinHierarchy")):
            a, b = self.task(), self.task()
            other, outcome = connect(self.path), []
            self.db.execute("BEGIN IMMEDIATE")
            first(self.db, a, b)
            def run():
                try:
                    other.execute("BEGIN IMMEDIATE"); second(other, a, b); other.execute("COMMIT"); outcome.append("saved")
                except sqlite3.Error as error:
                    outcome.append(str(error)); other.execute("ROLLBACK")
            thread = threading.Thread(target=run); thread.start()
            time.sleep(0.1)
            self.assertEqual(outcome, [], "The second writer did not wait")
            self.db.execute("COMMIT"); thread.join(); other.close()
            self.assertEqual(outcome, [message])

    # Trash

    def test_only_trash_can_be_deleted_and_nothing_live_sits_in_it(self):
        project = self.project(); a = self.task(project=project); b = self.task(a, project)
        self.refused("notInTrash", "DELETE FROM task WHERE id = ?", b)
        self.refused("notInTrash", "DELETE FROM project WHERE id = ?", project)
        batch = op._new_batch(self.db, "task", a, NOW)
        self.refused("liveInsideTrash", "UPDATE task SET trashID = ?, version = version + 1 WHERE id = ?", batch, a)
        self.refused("liveInsideTrash", "UPDATE project SET trashID = ?, version = version + 1 WHERE id = ?", batch, project)
        self.transaction(op.trash_task, a, NOW)
        self.refused("liveInsideTrash", self.task, a)
        self.refused("liveInsideTrash", "UPDATE task SET trashID = NULL, version = version + 1 WHERE id = ?", b)
        self.refused("CHECK", "UPDATE trash SET purgeAfter = trashedAt")

    def test_restore_brings_back_exactly_one_deletion(self):
        project = self.project(); a = self.task(project=project); b = self.task(a, project); c = self.task(b, project); other = self.task()
        self.depend(c, other)
        earlier = self.transaction(op.trash_task, c, NOW)
        later = self.transaction(op.trash_project, project, NOW + op.DAY)
        self.transaction(op.restore, later, NOW + 2 * op.DAY)
        state = lambda id: self.db.execute("SELECT trashID, parentTaskID, projectID FROM task WHERE id = ?", (id,)).fetchone()
        self.assertEqual((state(a), state(b)), ((None, None, project), (None, a, project)))
        self.assertEqual(state(c)[0], earlier)
        self.transaction(op.restore, earlier, NOW + 3 * op.DAY)
        self.assertEqual(state(c), (None, b, project))
        self.assertEqual(self.one("SELECT count(*) FROM taskDependency"), 1)
        self.assertEqual(self.one("SELECT count(*) FROM trash"), 0)

    def test_restore_into_a_parent_still_in_trash(self):
        a = self.task(); b = self.task(a)
        inner = self.transaction(op.trash_task, b, NOW)
        self.transaction(op.trash_task, a, NOW + 1)
        self.transaction(op.restore, inner, NOW + 2)
        self.assertEqual(self.db.execute("SELECT trashID, parentTaskID FROM task WHERE id = ?", (b,)).fetchone(), (None, None))

    def test_purge_after_30_days_and_not_before(self):
        category = self.category(); project = self.project(); a = self.task(project=project, categoryID=category); b = self.task(a, project)
        keep = self.task(categoryID=category); self.depend(keep, a)
        self.db.execute("INSERT INTO taskOccurrence VALUES (?, '2026-03-08', ?, 'completed', NULL, NULL, NULL)", (a, op.new_id()))
        inner = self.transaction(op.trash_task, b, NOW + 5)
        self.transaction(op.trash_project, project, NOW)
        self.assertEqual(self.transaction(op.purge, NOW + op.TRASH_PERIOD - 1), 0)
        self.assertEqual(self.transaction(op.purge, NOW + op.TRASH_PERIOD), 1)
        # b was deleted separately and later, so it stays, without its parent.
        self.assertEqual({i for (i,) in self.db.execute("SELECT id FROM task")}, {keep, b})
        self.assertEqual(self.one("SELECT count(*) FROM taskDependency") + self.one("SELECT count(*) FROM taskOccurrence"), 0)
        self.transaction(op.restore, inner, NOW + op.TRASH_PERIOD + 1)
        batch = op._new_batch(self.db, "category", category, NOW)
        self.db.execute("UPDATE category SET trashID = ?, version = 2 WHERE id = ?", (batch, category))
        self.transaction(op.purge, NOW, [batch])
        self.assertIsNone(self.one("SELECT categoryID FROM task WHERE id = ?", keep))

    def test_random_trash_restore_and_purge(self):
        """500 random steps. After each one the rules hold, and what was never purged is still there."""
        generator, now = random.Random(6), NOW
        ids = []
        for _ in range(40):
            ids.append(self.task(generator.choice([None] + ids)))
        alive = set(ids)
        for _ in range(500):
            now += generator.randrange(3 * op.DAY)
            batches = [b for (b,) in self.db.execute("SELECT id FROM trash")]
            live = [i for (i,) in self.db.execute("SELECT id FROM task WHERE trashID IS NULL")]
            step = generator.random()
            if step < 0.4 and live: self.transaction(op.trash_task, generator.choice(live), now)
            elif step < 0.85 and batches: self.transaction(op.restore, generator.choice(batches), now)
            else:
                due = {i for (i,) in self.db.execute("SELECT t.id FROM task t JOIN trash b ON b.id = t.trashID WHERE purgeAfter <= ?", (now,))}
                self.transaction(op.purge, now); alive -= due
            self.assertEqual({i for (i,) in self.db.execute("SELECT id FROM task")}, alive)
            self.assertEqual(self.one("SELECT count(*) FROM task c JOIN task p ON p.id = c.parentTaskID WHERE c.trashID IS NULL AND p.trashID IS NOT NULL"), 0)
            self.assertEqual(self.one("SELECT count(*) FROM trash b WHERE NOT EXISTS (SELECT 1 FROM task WHERE trashID = b.id)"), 0)
            self.assertEqual(self.db.execute("PRAGMA foreign_key_check").fetchall(), [])
        self.assertLess(len(alive), 40)

    # Backups and cost

    def test_seven_daily_and_four_weekly_backups(self):
        start, kept, oldest = datetime(2026, 1, 1, 3), set(), set()
        for day in range(200):
            for hour in (0, 9):
                kept = op.backups_to_keep(kept | {start + timedelta(days=day, hours=hour)})
            if day >= 60:
                self.assertEqual(len(kept), 11)
                ages = {(max(kept) - k).days for k in kept}
                self.assertEqual({age for age in ages if age < 7}, set(range(7)))
                oldest.add(max(ages))
        newest = max(kept)
        print("\nAge of the oldest backup in days:", min(oldest), "to", max(oldest))
        self.assertEqual((min(oldest), max(oldest)), (22, 28))
        # A long break removes nothing by itself.
        after_break = op.backups_to_keep(kept | {newest + timedelta(days=90)})
        self.assertGreaterEqual(len(after_break), 10)

    def test_cost_of_the_rules_at_heavy_size(self):
        generator, ids, depth = random.Random(7), [], {}
        started = time.time()
        self.db.execute("BEGIN IMMEDIATE")
        for n in range(10_000):
            parent = generator.choice(ids[-60:]) if ids and generator.random() < 0.4 else None
            if parent and depth[parent] >= 6: parent = None
            id = self.task(parent); depth[id] = depth[parent] + 1 if parent else 0; ids.append(id)
        tasks = time.time() - started
        started, added = time.time(), 0
        while added < 3_000:
            i = generator.randrange(1, 10_000)
            try: self.depend(ids[i], ids[generator.randrange(max(0, i - 500), i)]); added += 1
            except sqlite3.IntegrityError: pass
        dependencies = time.time() - started
        self.db.execute("COMMIT")
        root = self.task(); level = [root]
        for n in range(200): level.append(self.task(generator.choice(level)))
        started = time.time(); self.transaction(op.trash_task, root, NOW); trash = time.time() - started
        print(f"\n10,000 tasks {tasks:.2f} s, 3,000 dependencies {dependencies:.2f} s, 201 tasks to Trash {trash * 1000:.0f} ms")
        self.assertLess(tasks + dependencies, 20)


if __name__ == "__main__":
    print("SQLite", sqlite3.sqlite_version)
    unittest.main()
