import GRDB

enum StoreError: Error {
    case newerFormat
}

final class Store: Sendable {
    let writer: any DatabaseWriter

    convenience init(path: String) throws {
        var configuration = Configuration()
        configuration.prepareDatabase { db in
            try db.execute(sql: "PRAGMA mmap_size = 1073741824")
        }
        try self.init(writer: DatabasePool(path: path, configuration: configuration))
    }

    static func inMemory() throws -> Store {
        try Store(writer: DatabaseQueue())
    }

    private init(writer: any DatabaseWriter) throws {
        if try writer.read(Store.migrator.hasBeenSuperseded) {
            throw StoreError.newerFormat
        }
        try Store.migrator.migrate(writer)
        self.writer = writer
    }

    private static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("v1") { db in
            for sql in Tables.all {
                try db.execute(sql: sql)
            }
        }
        return migrator
    }
}
