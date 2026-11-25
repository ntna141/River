enum Tables {
    static let namespaces = """
        CREATE TABLE IF NOT EXISTS namespaces (
            id     INTEGER PRIMARY KEY AUTOINCREMENT,
            name   TEXT NOT NULL UNIQUE,
            schema TEXT NOT NULL
        )
        """

    static let documents = """
        CREATE TABLE IF NOT EXISTS documents (
            id            INTEGER PRIMARY KEY,
            namespace_id  INTEGER NOT NULL REFERENCES namespaces(id) ON DELETE CASCADE,
            external_id   TEXT NOT NULL,
            deleted_at    INTEGER,
            pending_at    INTEGER,
            system_fields BLOB,
            UNIQUE (namespace_id, external_id)
        )
        """

    static let documentsPending = """
        CREATE INDEX IF NOT EXISTS documents_pending ON documents(pending_at) WHERE pending_at IS NOT NULL
        """

    static let attributes = """
        CREATE TABLE IF NOT EXISTS attributes (
            document_id INTEGER NOT NULL REFERENCES documents(id) ON DELETE CASCADE,
            name        TEXT NOT NULL,
            value,
            modified_at INTEGER NOT NULL,
            PRIMARY KEY (document_id, name)
        ) WITHOUT ROWID
        """

    static let filterIndex = """
        CREATE TABLE IF NOT EXISTS filter_index (
            namespace_id INTEGER NOT NULL,
            name         TEXT NOT NULL,
            value        NOT NULL,
            document_id  INTEGER NOT NULL REFERENCES documents(id) ON DELETE CASCADE,
            PRIMARY KEY (namespace_id, name, value, document_id)
        ) WITHOUT ROWID
        """

    static let filterIndexByDocument = """
        CREATE INDEX IF NOT EXISTS filter_index_by_document ON filter_index(document_id)
        """

    static let syncState = """
        CREATE TABLE IF NOT EXISTS sync_state (
            id   INTEGER PRIMARY KEY CHECK (id = 1),
            data BLOB,
            user TEXT
        )
        """

    static let zoneDeletes = """
        CREATE TABLE IF NOT EXISTS zone_deletes (
            name TEXT PRIMARY KEY
        ) WITHOUT ROWID
        """

    static let vectorBlocks = """
        CREATE TABLE IF NOT EXISTS vector_blocks (
            id           INTEGER PRIMARY KEY,
            namespace_id INTEGER NOT NULL,
            name         TEXT NOT NULL,
            ids          BLOB NOT NULL,
            vectors      BLOB NOT NULL
        )
        """

    static let vectorBlocksByName = """
        CREATE INDEX IF NOT EXISTS vector_blocks_by_name ON vector_blocks(namespace_id, name, id)
        """

    static let vectorSlots = """
        CREATE TABLE IF NOT EXISTS vector_slots (
            document_id INTEGER NOT NULL,
            name        TEXT NOT NULL,
            block_id    INTEGER NOT NULL,
            slot        INTEGER NOT NULL,
            PRIMARY KEY (document_id, name)
        ) WITHOUT ROWID
        """

    static let all = [
        namespaces, documents, documentsPending, attributes, filterIndex, filterIndexByDocument, syncState, zoneDeletes,
        vectorBlocks, vectorBlocksByName, vectorSlots,
    ]

    static func fullTextName(namespaceID: Int64) -> String {
        "fts_\(namespaceID)"
    }

    static func fullText(namespaceID: Int64, columnCount: Int) -> String {
        precondition(columnCount > 0, "a full-text table needs at least one column")
        let columns = (0..<columnCount).map { "c\($0)" }.joined(separator: ", ")
        return "CREATE VIRTUAL TABLE IF NOT EXISTS \(fullTextName(namespaceID: namespaceID)) USING fts5(\(columns))"
    }
}
