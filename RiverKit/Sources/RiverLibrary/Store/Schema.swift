import Foundation
import GRDB
import Loro

enum Schema {
    static func open(path: String, access: Library.Access = .application) throws -> DatabasePool {
        if access == .appExtension && !FileManager.default.fileExists(atPath: path) {
            throw SharedLibrary.Failure.needsApp
        }
        var configuration = Configuration()
        #if os(iOS)
        configuration.observesSuspensionNotifications = true
        #endif
        configuration.maximumReaderCount = 4
        configuration.busyMode = .timeout(5)
        configuration.prepareDatabase { db in
            try db.execute(sql: "PRAGMA cache_size = -1024")
        }
        let pool = try DatabasePool(path: path, configuration: configuration)
        let migrator = migrator
        if try pool.read(migrator.hasBeenSuperseded) {
            throw LibraryError.newerFormat
        }
        switch access {
        case .application:
            try migrator.migrate(pool)
        case .appExtension:
            guard try pool.read(migrator.hasCompletedMigrations) else { throw SharedLibrary.Failure.needsApp }
        }
        return pool
    }

    static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("library") { db in
            try db.execute(sql: tables)
        }
        migrator.registerMigration("asset") { db in
            try db.execute(
                sql: """
                    ALTER TABLE items ADD COLUMN asset TEXT;
                    ALTER TABLE items ADD COLUMN cloud_asset TEXT;
                    CREATE INDEX items_by_asset ON items(asset) WHERE asset IS NOT NULL;
                    CREATE INDEX items_by_cloud_asset ON items(cloud_asset) WHERE cloud_asset IS NOT NULL;
                    """
            )
            let edits = try db.makeStatement(sql: "SELECT bytes FROM edits WHERE item_id = ? ORDER BY seq")
            let update = try db.makeStatement(sql: "UPDATE items SET asset = ?, cloud_asset = ? WHERE id = ?")
            let rows = try Row.fetchCursor(db, sql: "SELECT id, snapshot FROM items")
            while let row = try rows.next() {
                let id: String = row["id"]
                let document = LoroDoc()
                guard (try? document.import(bytes: row["snapshot"] as Data)) != nil else { continue }
                for edit in try Data.fetchAll(edits, arguments: [id]) {
                    _ = try? document.import(bytes: edit)
                }
                let fields = document.getMap(id: "item")
                let keys = ["asset", "cloudAsset"].map { key -> String? in
                    if case let .string(stored)? = fields.get(key: key)?.asValue() { stored } else { nil }
                }
                if keys.contains(where: { $0 != nil }) {
                    try update.execute(arguments: [keys[0], keys[1], id])
                }
            }
        }
        migrator.registerMigration("20261217222047_link_downloads") { db in
            try db.execute(sql: """
                CREATE TABLE link_downloads (
                    id TEXT PRIMARY KEY NOT NULL,
                    url TEXT NOT NULL,
                    page BLOB,
                    notes TEXT NOT NULL,
                    created INTEGER NOT NULL,
                    updated INTEGER NOT NULL,
                    state TEXT NOT NULL,
                    attempts INTEGER NOT NULL,
                    ticket TEXT NOT NULL
                )
                """)
        }
        migrator.registerMigration("20261217223752_link_download_session") { db in
            try db.execute(sql: "ALTER TABLE link_downloads ADD COLUMN session_id TEXT")
        }
        migrator.registerMigration("20261218183710_restore_link_kind") { db in
            let candidates = try String.fetchAll(db, sql: "SELECT id FROM items WHERE kind IS NULL AND link IS NOT NULL")
            let restore = try db.makeStatement(sql: "UPDATE items SET kind = 'link' WHERE id = ?")
            for rawID in candidates {
                let id = Item.ID(rawValue: rawID)
                do {
                    guard try Docs.load(db, id, author: 0).doc.item.kind == .link else { continue }
                } catch LibraryError.corrupt {
                    continue
                }
                let previous = try Files.picture(db, of: id)?.file
                try restore.execute(arguments: [rawID])
                if try Files.picture(db, of: id)?.file != previous {
                    try Items.setEmbedded(db, id, model: nil)
                }
            }
        }
        migrator.registerMigration("20261221044313_shared_image_imports") { db in
            try db.execute(sql: """
                ALTER TABLE link_downloads ADD COLUMN image_asset TEXT;
                CREATE UNIQUE INDEX queued_images ON link_downloads(image_asset) WHERE image_asset IS NOT NULL;
                """)
        }
        migrator.registerMigration("20261221060101_link_preview_ocr") { db in
            try db.execute(sql: """
                ALTER TABLE items ADD COLUMN ocr TEXT;
                CREATE INDEX pending_link_ocr ON items(embedded_model, row) WHERE kind = 'link' AND ocr IS NULL;

                DROP TRIGGER items_search_insert;
                DROP TRIGGER items_search_update;
                DROP TRIGGER items_search_delete;
                DROP TABLE search;

                CREATE VIRTUAL TABLE search USING fts5(
                    text, app, window_title, ocr,
                    content='items', content_rowid='row', tokenize='unicode61 remove_diacritics 2', prefix='2 3'
                );
                INSERT INTO search(search) VALUES ('rebuild');

                CREATE TRIGGER items_search_insert AFTER INSERT ON items BEGIN
                    INSERT INTO search(rowid, text, app, window_title, ocr)
                        VALUES (new.row, new.text, new.app, new.window_title, new.ocr);
                END;

                CREATE TRIGGER items_search_update AFTER UPDATE OF text, app, window_title, ocr, kind ON items
                WHEN old.text IS NOT new.text OR old.app IS NOT new.app OR old.window_title IS NOT new.window_title
                    OR (new.kind = 'link' AND old.ocr IS NOT new.ocr)
                    OR (old.kind IS NOT new.kind AND old.ocr IS NOT NULL) BEGIN
                    INSERT INTO search(search, rowid, text, app, window_title, ocr)
                        VALUES ('delete', old.row, old.text, old.app, old.window_title, old.ocr);
                    UPDATE items SET ocr = NULL WHERE row = new.row AND old.kind IS NOT new.kind AND ocr IS NOT NULL;
                    INSERT INTO search(rowid, text, app, window_title, ocr)
                        SELECT row, text, app, window_title, ocr FROM items WHERE row = new.row;
                END;

                CREATE TRIGGER items_search_delete AFTER DELETE ON items BEGIN
                    INSERT INTO search(search, rowid, text, app, window_title, ocr)
                        VALUES ('delete', old.row, old.text, old.app, old.window_title, old.ocr);
                END;

                CREATE TRIGGER link_ocr_insert AFTER INSERT ON files BEGIN
                    UPDATE items SET ocr = NULL WHERE id = new.item_id AND ocr IS NOT NULL;
                END;

                CREATE TRIGGER link_ocr_delete AFTER DELETE ON files BEGIN
                    UPDATE items SET ocr = NULL WHERE id = old.item_id AND ocr IS NOT NULL;
                END;

                CREATE TRIGGER link_ocr_update AFTER UPDATE OF name, type, size, crop_x, crop_y, crop_width, crop_height ON files
                WHEN old.name IS NOT new.name OR old.type IS NOT new.type OR old.size IS NOT new.size
                    OR old.crop_x IS NOT new.crop_x OR old.crop_y IS NOT new.crop_y
                    OR old.crop_width IS NOT new.crop_width OR old.crop_height IS NOT new.crop_height BEGIN
                    UPDATE items SET ocr = NULL WHERE id = new.item_id AND ocr IS NOT NULL;
                END;
                """)
        }
        migrator.registerMigration("20261221075323_queued_import_tags") { db in
            try db.execute(sql: "ALTER TABLE link_downloads ADD COLUMN tags TEXT")
        }
        migrator.registerMigration("20261224010003_unused_images") { db in
            try db.execute(sql: """
                CREATE TABLE unused_images (
                    file_id TEXT NOT NULL PRIMARY KEY REFERENCES files(id) ON DELETE CASCADE,
                    since   INTEGER NOT NULL
                ) WITHOUT ROWID
                """)
        }
        migrator.registerMigration("20261224034500_trash") { db in
            try db.execute(sql: """
                ALTER TABLE items ADD COLUMN trashed INTEGER;
                CREATE INDEX items_by_trashed ON items(trashed) WHERE trashed IS NOT NULL;
                """)
            let update = try db.makeStatement(sql: "UPDATE items SET trashed = ? WHERE id = ?")
            for id in try String.fetchAll(db, sql: "SELECT id FROM items") {
                do {
                    guard let trashed = try Docs.load(db, Item.ID(rawValue: id), author: 0).doc.trashed else { continue }
                    try update.execute(arguments: [trashed.milliseconds, id])
                } catch LibraryError.corrupt {
                    continue
                }
            }
        }
        migrator.registerMigration("20261224093000_undoable_edits") { db in
            try db.execute(sql: """
                CREATE TABLE undoable_edits (
                    row            INTEGER PRIMARY KEY,
                    item_id        TEXT NOT NULL REFERENCES items(id) ON DELETE CASCADE,
                    before         TEXT NOT NULL,
                    version_before BLOB NOT NULL,
                    version_after  BLOB NOT NULL,
                    edited         INTEGER NOT NULL
                );
                CREATE INDEX undoable_edits_by_item ON undoable_edits(item_id, row);
                """)
        }
        migrator.registerMigration("20261225120000_restore_file_kind") { db in
            let candidates = try String.fetchAll(db, sql: "SELECT id FROM items WHERE kind IS NULL")
            let restore = try db.makeStatement(sql: "UPDATE items SET kind = 'file' WHERE id = ?")
            for rawID in candidates {
                let id = Item.ID(rawValue: rawID)
                do {
                    guard try Docs.load(db, id, author: 0).doc.item.kind == .file else { continue }
                } catch LibraryError.corrupt {
                    continue
                }
                let previous = try Files.picture(db, of: id)?.file
                try restore.execute(arguments: [rawID])
                if try Files.picture(db, of: id)?.file != previous {
                    try Items.setEmbedded(db, id, model: nil)
                }
            }
        }
        migrator.registerMigration("20261225132000_file_reading") { db in
            try db.execute(sql: """
                CREATE TABLE file_reading (
                    file_id    TEXT NOT NULL PRIMARY KEY REFERENCES files(id) ON DELETE CASCADE,
                    next       INTEGER NOT NULL,
                    recognized INTEGER NOT NULL,
                    finished   INTEGER NOT NULL
                ) WITHOUT ROWID
                """)
        }
        migrator.registerMigration("20261225150000_file_imports") { db in
            try db.execute(sql: "ALTER TABLE link_downloads ADD COLUMN file_name TEXT")
        }
        migrator.registerMigration("20261225170000_whole_files") { db in
            try db.execute(sql: """
                DELETE FROM file_reading WHERE file_id IN (
                    SELECT file_id FROM file_text GROUP BY file_id HAVING sum(length(CAST(text AS BLOB))) >= 500000
                )
                """)
        }
        migrator.registerMigration("20261226190000_app_icons") { db in
            try db.execute(sql: """
                CREATE TABLE app_icons (
                    item_id TEXT NOT NULL PRIMARY KEY REFERENCES items(id) ON DELETE CASCADE,
                    icon    BLOB NOT NULL
                );
                CREATE INDEX items_by_app ON items(bundle_id) WHERE bundle_id IS NOT NULL AND trashed IS NULL;
                """)
            for id in try String.fetchAll(db, sql: "SELECT id FROM items WHERE bundle_id IS NOT NULL") {
                do {
                    try AppIconStore.copy(db, from: Docs.load(db, Item.ID(rawValue: id), author: 0).doc)
                } catch LibraryError.corrupt {
                    continue
                }
            }
        }
        migrator.registerMigration("20261229120000_edited") { db in
            try db.execute(sql: """
                ALTER TABLE items ADD COLUMN edited INTEGER NOT NULL DEFAULT 0;
                UPDATE items SET edited = max(
                    created, coalesce((SELECT max(undoable_edits.edited) FROM undoable_edits WHERE item_id = items.id), created)
                );
                DROP INDEX items_by_place;
                DROP INDEX items_by_origin;
                CREATE INDEX items_by_place ON items(pin, edited DESC, id DESC);
                CREATE INDEX items_by_origin ON items(origin, pin, edited DESC, id DESC);
                """)
            let update = try db.makeStatement(sql: "UPDATE items SET edited = max(edited, ?) WHERE id = ?")
            for id in try String.fetchAll(db, sql: "SELECT id FROM items") {
                do {
                    guard let edited = try Docs.load(db, Item.ID(rawValue: id), author: 0).doc.edited else { continue }
                    try update.execute(arguments: [edited.milliseconds, id])
                } catch LibraryError.corrupt {
                    continue
                }
            }
        }
        migrator.registerMigration("20261230173000_file_reading_attempts") { db in
            try db.execute(sql: "ALTER TABLE file_reading ADD COLUMN attempts INTEGER NOT NULL DEFAULT 0")
        }
        return migrator
    }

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
            origin         TEXT,
            embedded_model TEXT,
            auto_tagged    INTEGER NOT NULL DEFAULT 0,
            pin            REAL,
            preview        TEXT NOT NULL DEFAULT '',
            text           TEXT NOT NULL DEFAULT '',
            snapshot       BLOB NOT NULL,
            version        BLOB NOT NULL
        );

        CREATE INDEX items_by_place ON items(pin, created DESC, id DESC);

        CREATE INDEX items_by_embedding ON items(embedded_model, modified);

        CREATE INDEX items_by_origin ON items(origin, pin, created DESC, id DESC);

        CREATE TABLE cloud_records (
            record   TEXT NOT NULL PRIMARY KEY,
            kind     TEXT NOT NULL,
            parent   TEXT,
            parent2  TEXT,
            revision INTEGER NOT NULL DEFAULT 1,
            uploaded INTEGER,
            deleted  INTEGER NOT NULL DEFAULT 0,
            cloud    BLOB
        ) WITHOUT ROWID;

        CREATE INDEX cloud_records_pending ON cloud_records(record)
            WHERE deleted = 1 OR uploaded IS NOT revision;

        CREATE INDEX cloud_records_by_parent ON cloud_records(parent)
            WHERE parent IS NOT NULL;

        CREATE INDEX cloud_records_by_parent2 ON cloud_records(parent2)
            WHERE parent2 IS NOT NULL;

        CREATE TABLE cloud_waiting (
            record  TEXT NOT NULL PRIMARY KEY,
            kind    TEXT NOT NULL,
            parent  TEXT NOT NULL,
            parent2 TEXT,
            payload BLOB NOT NULL,
            cloud   BLOB NOT NULL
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

        CREATE TABLE tags (
            id      TEXT NOT NULL PRIMARY KEY,
            name    TEXT NOT NULL UNIQUE,
            created INTEGER NOT NULL
        ) WITHOUT ROWID;

        CREATE TABLE item_tags (
            item_id TEXT NOT NULL REFERENCES items(id) ON DELETE CASCADE,
            tag_id  TEXT NOT NULL REFERENCES tags(id) ON DELETE CASCADE,
            kind    INTEGER NOT NULL DEFAULT 0,
            PRIMARY KEY (item_id, tag_id)
        ) WITHOUT ROWID;

        CREATE INDEX item_tags_by_tag ON item_tags(tag_id, item_id);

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
            crop_height REAL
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
            file_id     TEXT REFERENCES files(id) ON DELETE CASCADE,
            page        INTEGER,
            UNIQUE (item_id, position)
        );

        CREATE INDEX vectors_by_file ON vectors(file_id) WHERE file_id IS NOT NULL;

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
