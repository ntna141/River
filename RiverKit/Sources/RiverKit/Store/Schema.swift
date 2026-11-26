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
                    row            INTEGER PRIMARY KEY,
                    id             TEXT NOT NULL UNIQUE,
                    created        INTEGER NOT NULL DEFAULT 0,
                    modified       INTEGER NOT NULL DEFAULT 0,
                    link           TEXT,
                    text           TEXT NOT NULL DEFAULT '',
                    embedded_model TEXT,
                    generation     INTEGER NOT NULL DEFAULT 0,
                    snapshot       BLOB NOT NULL
                );

                CREATE INDEX items_by_created ON items(created DESC, id DESC);

                CREATE INDEX items_by_embedding ON items(embedded_model, modified);

                CREATE TABLE item_state (
                    item_id  TEXT NOT NULL PRIMARY KEY REFERENCES items(id) ON DELETE CASCADE,
                    version  BLOB NOT NULL,
                    uploaded BLOB,
                    cloud    BLOB
                ) WITHOUT ROWID;

                CREATE TABLE cloud_deletes (
                    item_id TEXT NOT NULL PRIMARY KEY
                ) WITHOUT ROWID;

                CREATE TABLE sync_state (
                    id   INTEGER PRIMARY KEY CHECK (id = 1),
                    data BLOB,
                    user TEXT
                );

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
                    id          INTEGER PRIMARY KEY,
                    item_id     TEXT NOT NULL REFERENCES items(id) ON DELETE CASCADE,
                    position    INTEGER NOT NULL,
                    model       TEXT NOT NULL,
                    start       INTEGER NOT NULL,
                    end         INTEGER NOT NULL,
                    fingerprint BLOB NOT NULL,
                    vector      BLOB NOT NULL,
                    UNIQUE (item_id, position)
                );

                CREATE VIRTUAL TABLE search USING fts5(
                    text, content='items', content_rowid='row', tokenize='unicode61 remove_diacritics 2', prefix='2 3'
                );

                CREATE TRIGGER items_search_insert AFTER INSERT ON items BEGIN
                    INSERT INTO search(rowid, text) VALUES (new.row, new.text);
                END;

                CREATE TRIGGER items_search_update AFTER UPDATE OF text ON items WHEN old.text IS NOT new.text BEGIN
                    INSERT INTO search(search, rowid, text) VALUES ('delete', old.row, old.text);
                    INSERT INTO search(rowid, text) VALUES (new.row, new.text);
                END;

                CREATE TRIGGER items_search_delete AFTER DELETE ON items BEGIN
                    INSERT INTO search(search, rowid, text) VALUES ('delete', old.row, old.text);
                END;
                """)
        }
        return migrator
    }
}
