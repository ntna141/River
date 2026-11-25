import GRDB

enum Schema {
    static func open(path: String) throws -> DatabasePool {
        let pool = try DatabasePool(path: path)
        if try pool.read(migrator.hasBeenSuperseded) {
            throw LibraryError.newerFormat
        }
        try migrator.migrate(pool)
        return pool
    }

    private static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("v1") { db in
            try db.execute(sql: """
                CREATE TABLE items (
                    id         TEXT NOT NULL PRIMARY KEY,
                    created    INTEGER NOT NULL DEFAULT 0,
                    link       TEXT,
                    text       TEXT NOT NULL DEFAULT '',
                    generation INTEGER NOT NULL DEFAULT 0,
                    snapshot   BLOB NOT NULL
                );

                CREATE INDEX items_by_created ON items(created DESC, id DESC);

                CREATE TABLE edits (
                    item_id TEXT NOT NULL REFERENCES items(id) ON DELETE CASCADE,
                    seq     INTEGER NOT NULL,
                    bytes   BLOB NOT NULL,
                    PRIMARY KEY (item_id, seq)
                ) WITHOUT ROWID;

                CREATE TABLE item_tags (
                    item_id TEXT NOT NULL REFERENCES items(id) ON DELETE CASCADE,
                    tag     TEXT NOT NULL,
                    PRIMARY KEY (item_id, tag)
                ) WITHOUT ROWID;

                CREATE INDEX item_tags_by_tag ON item_tags(tag, item_id);

                CREATE TABLE files (
                    id      TEXT NOT NULL PRIMARY KEY,
                    item_id TEXT NOT NULL REFERENCES items(id) ON DELETE CASCADE,
                    name    TEXT NOT NULL,
                    type    TEXT NOT NULL,
                    size    INTEGER,
                    preview BLOB
                );

                CREATE INDEX files_by_item ON files(item_id);

                CREATE INDEX files_stored ON files(id) WHERE size IS NOT NULL;

                CREATE TABLE vectors (
                    id       INTEGER PRIMARY KEY,
                    item_id  TEXT NOT NULL REFERENCES items(id) ON DELETE CASCADE,
                    position INTEGER NOT NULL,
                    model    TEXT NOT NULL,
                    vector   BLOB NOT NULL,
                    UNIQUE (item_id, position)
                );
                """)
        }
        return migrator
    }
}
