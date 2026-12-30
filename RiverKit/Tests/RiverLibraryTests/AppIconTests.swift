import Foundation
import GRDB
import Testing
@testable import RiverLibrary

@Suite(.timeLimit(.minutes(1))) struct AppIconTests {
    private let icon = Data((0..<4000).map { UInt8($0 % 251) })
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func source(_ app: String) -> Item.Source {
        .app(name: app, bundleID: "test.\(app)", window: nil, url: nil)
    }

    @Test func onlyTheNewestItemOfAnAppCarriesItsIcon() async throws {
        try await withLibrary { library, directory in
            let older = try await library.add("older", source: source("maps"), at: start)
            let newer = try await library.add("newer", source: source("maps"), at: start.addingTimeInterval(60))
            try await library.add("note")
            #expect(try await library.appsWithoutIcon() == ["test.maps"])
            #expect(try await library.appIcon(for: "test.maps") == nil)

            try execute(directory, "UPDATE items SET embedded_model = 'model', modified = 5")
            let before = try await library.items()
            #expect(try await library.setAppIcon(icon, for: "test.maps"))
            #expect(try await library.appIcon(for: "test.maps") == icon)
            #expect(try await library.appsWithoutIcon().isEmpty)
            #expect(try await library.items() == before)
            #expect(try await copy(library, newer).appIcon == icon)
            #expect(try await copy(library, older).appIcon == nil)
            let untouched = try await database(directory).read {
                try Int.fetchOne($0, sql: "SELECT count(*) FROM items WHERE embedded_model = 'model' AND modified = 5")
            }
            #expect(untouched == 3)
            try await expect(library, signals: false) { _ = try await library.setAppIcon(icon, for: "test.maps") }
            #expect(try await library.setAppIcon(icon, for: "test.unknown") == false)
        }
    }

    @Test func anIconOutlivesTheItemThatCarriedIt() async throws {
        try await withLibrary { library, _ in
            let kept = try await library.add("kept", source: source("maps"), at: start)
            let carrier = try await library.add("carrier", source: source("maps"), at: start.addingTimeInterval(60))
            _ = try await library.setAppIcon(icon, for: "test.maps")

            try await library.trash([carrier])
            #expect(try await library.appIcon(for: "test.maps") == icon)
            #expect(try await library.appsWithoutIcon() == ["test.maps"])
            #expect(try await library.setAppIcon(icon, for: "test.maps"))
            #expect(try await copy(library, kept).appIcon == icon)
            try await library.delete(carrier)
            #expect(try await library.appIcon(for: "test.maps") == icon)
            #expect(try await library.appsWithoutIcon().isEmpty)
            try await library.delete(kept)
            #expect(try await library.appIcon(for: "test.maps") == nil)
        }
    }

    @Test func anUnreadableItemIsPassedOver() async throws {
        try await withLibrary { library, directory in
            let fine = try await library.add("fine", source: source("maps"), at: start)
            let broken = try await library.add("broken", source: source("maps"), at: start.addingTimeInterval(60))
            try execute(directory, "UPDATE items SET snapshot = ? WHERE id = ?", [Data("garbage".utf8), broken.rawValue])
            #expect(try await library.setAppIcon(icon, for: "test.maps"))
            #expect(try await copy(library, fine).appIcon == icon)
        }
    }

    @Test func anIconReachesTheOtherDeviceAndSurvivesEditsThere() async throws {
        let cloud = FakeCloud()
        let (mac, phone) = (try await Device(cloud), try await Device(cloud))
        let id = try await mac.library.add("shared", source: source("maps"))
        try await settle([mac, phone])
        #expect(try await phone.library.appIcon(for: "test.maps") == nil)

        _ = try await mac.library.setAppIcon(icon, for: "test.maps")
        try await phone.library.setText("shared, edited", of: id)
        try await settle([mac, phone])
        for device in [mac, phone] {
            #expect(try await device.library.appIcon(for: "test.maps") == icon)
            #expect(try await device.library.item(id).text == "shared, edited")
            #expect(try await device.isIdle())
        }
        for round in 0..<3 {
            try await phone.library.setText(bulk() + "\(round)", of: id)
        }
        try await settle([mac, phone])
        try await mac.relaunch()
        #expect(try await mac.library.appIcon(for: "test.maps") == icon)
    }

    @Test func upgradeFindsIconsSentByANewerVersion() throws {
        let pool = try DatabaseQueue()
        try Schema.migrator.migrate(pool, upTo: "20261225170000_whole_files")
        let (sent, plain, broken) = (Item.ID(), Item.ID(), Item.ID())
        try pool.write { db in
            for (id, app) in [(sent, "maps"), (plain, "mail"), (broken, "chat")] {
                let doc = try ItemDoc(id, author: 1)
                try doc.fill(text: "note", source: source(app), at: start)
                if id == sent { try doc.setAppIcon(icon) }
                try Items.insert(db, id, snapshot: id == broken ? Data("garbage".utf8) : doc.snapshot(), version: doc.version)
                try db.execute(
                    sql: "UPDATE items SET created = ?, modified = ?, bundle_id = ? WHERE id = ?",
                    arguments: [start.milliseconds, start.milliseconds, "test.\(app)", id.rawValue]
                )
            }
        }
        try Schema.migrator.migrate(pool)
        let (icons, missing) = try pool.read { db in
            (try ["maps", "mail"].map { try AppIconStore.icon(db, of: "test.\($0)") }, try AppIconStore.missing(db))
        }
        #expect(icons == [icon, nil])
        #expect(missing == ["test.chat", "test.mail"])
    }
}
