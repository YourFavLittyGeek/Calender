"""Plain-SQL reproduction, without GRDB, of the "no such table" error seen in check R7-four-processes.

Needs all of: foreign keys on, a trigger that writes to an FTS5 table, another connection that changed the schema
after this one read it, and no earlier use of the FTS5 table on this connection. The write is refused, the
transaction can be rolled back, and a retry works. Seen in SQLite 3.45.1 and not in 3.55.0.
"""
import os, sqlite3, tempfile

SCHEMA = """
CREATE TABLE task(id INTEGER PRIMARY KEY, uid BLOB UNIQUE, n TEXT, parent REFERENCES task(uid));
INSERT INTO task(id, uid, n) VALUES (1, x'01', 'abc');
CREATE VIRTUAL TABLE s USING fts5(n, content='task', content_rowid='id', tokenize='trigram case_sensitive 1');
INSERT INTO s(s) VALUES ('rebuild');
CREATE TRIGGER t AFTER UPDATE OF n ON task WHEN old.n <> new.n BEGIN
    INSERT INTO s(s, rowid, n) VALUES ('delete', old.id, old.n);
    INSERT INTO s(rowid, n) VALUES (new.id, new.n);
END;
"""

def attempt(foreign_keys, other_changes_schema, read_index_first):
    with tempfile.TemporaryDirectory() as directory:
        path = os.path.join(directory, "store.sqlite")
        setup = sqlite3.connect(path, isolation_level=None)
        setup.execute("PRAGMA journal_mode = WAL")
        setup.executescript(SCHEMA)
        setup.close()
        writer = sqlite3.connect(path, isolation_level=None)
        writer.execute(f"PRAGMA foreign_keys = {foreign_keys}")
        writer.execute("SELECT * FROM sqlite_master LIMIT 1").fetchall()
        if read_index_first:
            writer.execute("SELECT rowid FROM s LIMIT 1").fetchall()
        other = sqlite3.connect(path, isolation_level=None)
        if other_changes_schema:
            other.executescript("CREATE TABLE g(x); DROP TABLE g;")
        results = []
        for _ in range(2):
            writer.execute("BEGIN IMMEDIATE")
            try:
                writer.execute("UPDATE task SET uid = x'01', n = n || 'x' WHERE uid = x'01'")
                writer.execute("COMMIT")
                results.append("saved")
            except sqlite3.OperationalError as error:
                writer.execute("ROLLBACK")
                results.append(str(error))
        check = writer.execute("PRAGMA integrity_check").fetchone()[0]
        writer.close(); other.close()
        return results, check

print("SQLite", sqlite3.sqlite_version)
for case in [(1, 1, 0), (0, 1, 0), (1, 0, 0), (1, 1, 1)]:
    print("foreign keys %d, schema changed elsewhere %d, index read first %d:" % case, *attempt(*case))
