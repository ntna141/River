import GRDB

enum Storage {
    static func open(path: String) throws -> DatabasePool {
        let pool = try DatabasePool(path: path)
        if try pool.read(migrator.hasBeenSuperseded) {
            throw StoreError.newerFormat
        }
        try migrator.migrate(pool)
        return pool
    }

    private static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("v1") { db in
            try db.execute(sql: """
                CREATE TABLE docs (
                    id         TEXT PRIMARY KEY,
                    generation INTEGER NOT NULL DEFAULT 0,
                    snapshot   BLOB NOT NULL
                );

                CREATE TABLE edits (
                    doc_id TEXT NOT NULL REFERENCES docs(id) ON DELETE CASCADE,
                    seq    INTEGER NOT NULL,
                    bytes  BLOB NOT NULL,
                    PRIMARY KEY (doc_id, seq)
                ) WITHOUT ROWID;

                CREATE TABLE files (
                    id      TEXT PRIMARY KEY,
                    doc_id  TEXT NOT NULL REFERENCES docs(id) ON DELETE CASCADE,
                    name    TEXT NOT NULL,
                    type    TEXT NOT NULL,
                    size    INTEGER,
                    preview BLOB
                );

                CREATE INDEX files_by_doc ON files(doc_id);

                CREATE TABLE derived (
                    doc_id  TEXT NOT NULL REFERENCES docs(id) ON DELETE CASCADE,
                    key     TEXT NOT NULL,
                    payload BLOB NOT NULL,
                    PRIMARY KEY (doc_id, key)
                );

                CREATE TABLE changes (
                    number    INTEGER PRIMARY KEY AUTOINCREMENT,
                    doc_id    TEXT NOT NULL,
                    kind      TEXT NOT NULL CHECK (kind IN ('content', 'files', 'derived', 'deleted')),
                    from_sync INTEGER NOT NULL,
                    UNIQUE (doc_id, kind)
                );
                """)
        }
        return migrator
    }
}
