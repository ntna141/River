import GRDB

enum Schema {
    static let format = 3

    static func open(path: String) throws -> DatabasePool {
        var configuration = Configuration()
        configuration.maximumReaderCount = 2
        configuration.prepareDatabase { db in
            try db.execute(sql: "PRAGMA cache_size = -1024")
        }
        let pool = try DatabasePool(path: path, configuration: configuration)
        try pool.write { db in
            let found = try Int.fetchOne(db, sql: "PRAGMA user_version") ?? 0
            if found > format {
                throw LibraryError.newerFormat
            }
            if found == 0 {
                try db.execute(sql: tables)
                try db.execute(sql: "PRAGMA user_version = \(format)")
            } else if found == 2 {
                try db.execute(sql: pins)
                try Docs.copyPins(db)
                try db.execute(sql: "PRAGMA user_version = \(format)")
            }
        }
        return pool
    }

    private static let pins = """
        ALTER TABLE items ADD COLUMN pin REAL;

        DROP INDEX items_by_created;

        CREATE INDEX items_by_place ON items(pin, created DESC, id DESC);
        """

    private static let tables = """
        CREATE TABLE items (
            row            INTEGER PRIMARY KEY,
            id             TEXT NOT NULL UNIQUE,
            created        INTEGER NOT NULL DEFAULT 0,
            modified       INTEGER NOT NULL DEFAULT 0,
            link           TEXT,
            app            TEXT,
            bundle_id      TEXT,
            window_title   TEXT,
            kind           TEXT,
            text           TEXT NOT NULL DEFAULT '',
            embedded_model TEXT,
            generation     INTEGER NOT NULL DEFAULT 0,
            snapshot       BLOB NOT NULL,
            pin            REAL
        );

        CREATE INDEX items_by_place ON items(pin, created DESC, id DESC);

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
            id          TEXT NOT NULL PRIMARY KEY,
            item_id     TEXT NOT NULL REFERENCES items(id) ON DELETE CASCADE,
            name        TEXT NOT NULL,
            type        TEXT NOT NULL,
            size        INTEGER,
            preview     BLOB,
            crop_x      REAL,
            crop_y      REAL,
            crop_width  REAL,
            crop_height REAL,
            version     INTEGER NOT NULL DEFAULT 1,
            uploaded    INTEGER,
            cloud       BLOB
        );

        CREATE INDEX files_needing_upload ON files(id) WHERE uploaded IS NOT version;

        CREATE TABLE file_deletes (
            file_id TEXT NOT NULL PRIMARY KEY
        ) WITHOUT ROWID;

        CREATE TABLE waiting_files (
            id          TEXT NOT NULL PRIMARY KEY,
            item_id     TEXT NOT NULL,
            name        TEXT NOT NULL,
            type        TEXT NOT NULL,
            size        INTEGER NOT NULL,
            crop_x      REAL,
            crop_y      REAL,
            crop_width  REAL,
            crop_height REAL,
            cloud       BLOB NOT NULL
        );

        CREATE INDEX waiting_files_by_item ON waiting_files(item_id);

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
            file_id     TEXT REFERENCES files(id) ON DELETE CASCADE,
            page        INTEGER,
            UNIQUE (item_id, position)
        );

        CREATE VIRTUAL TABLE search USING fts5(
            text, app, window_title,
            content='items', content_rowid='row', tokenize='unicode61 remove_diacritics 2', prefix='2 3'
        );

        CREATE TRIGGER items_search_insert AFTER INSERT ON items BEGIN
            INSERT INTO search(rowid, text, app, window_title) VALUES (new.row, new.text, new.app, new.window_title);
        END;

        CREATE TRIGGER items_search_update AFTER UPDATE OF text, app, window_title ON items
        WHEN old.text IS NOT new.text OR old.app IS NOT new.app OR old.window_title IS NOT new.window_title BEGIN
            INSERT INTO search(search, rowid, text, app, window_title)
                VALUES ('delete', old.row, old.text, old.app, old.window_title);
            INSERT INTO search(rowid, text, app, window_title) VALUES (new.row, new.text, new.app, new.window_title);
        END;

        CREATE TRIGGER items_search_delete AFTER DELETE ON items BEGIN
            INSERT INTO search(search, rowid, text, app, window_title)
                VALUES ('delete', old.row, old.text, old.app, old.window_title);
        END;

        CREATE TABLE file_text (
            row     INTEGER PRIMARY KEY,
            file_id TEXT NOT NULL REFERENCES files(id) ON DELETE CASCADE,
            page    INTEGER NOT NULL,
            text    TEXT NOT NULL,
            UNIQUE (file_id, page)
        );

        CREATE VIRTUAL TABLE file_search USING fts5(
            text, content='file_text', content_rowid='row', tokenize='unicode61 remove_diacritics 2', prefix='2 3'
        );

        CREATE TRIGGER file_text_search_insert AFTER INSERT ON file_text BEGIN
            INSERT INTO file_search(rowid, text) VALUES (new.row, new.text);
        END;

        CREATE TRIGGER file_text_search_update AFTER UPDATE OF text ON file_text WHEN old.text IS NOT new.text BEGIN
            INSERT INTO file_search(file_search, rowid, text) VALUES ('delete', old.row, old.text);
            INSERT INTO file_search(rowid, text) VALUES (new.row, new.text);
        END;

        CREATE TRIGGER file_text_search_delete AFTER DELETE ON file_text BEGIN
            INSERT INTO file_search(file_search, rowid, text) VALUES ('delete', old.row, old.text);
        END;
        """
}
