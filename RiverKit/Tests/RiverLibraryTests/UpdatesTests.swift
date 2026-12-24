import Foundation
import Testing
@testable import RiverLibrary

@Suite(.timeLimit(.minutes(1))) struct UpdatesTests {
    @Test func updatesFireAfterEveryChangeToAnItem() async throws {
        try await withLibrary { library, directory in
            let item = try await library.add(bulk())
            try await expect(library, signals: true) { try await library.add() }
            try await expect(library, signals: true) { try await library.setText("a", of: item) }
            try await expect(library, signals: true) { try await library.tag(item, "t") }
            try await expect(library, signals: true) { try await library.untag(item, "t") }
            let file = try await library.addFile(to: item, name: "a", type: "public.data")
            try await expect(library, signals: true) {
                try await library.addFile(to: item, name: "b", type: "public.data", contents: try source(in: directory, "x"))
            }
            try await expect(library, signals: true) { try await library.setText("words", of: file) }
            try await expect(library, signals: false) { try await library.setText("words", of: file) }
            try await expect(library, signals: true) { try await library.removeFile(file) }
            try await expect(library, signals: true) { try await library.delete(item) }
        }
    }

    @Test func updatesStayQuietWhenNothingAnItemShowsChanged() async throws {
        try await withLibrary { library, _ in
            let item = try await library.add("text")
            try await expect(library, signals: false) { try await library.setText("text", of: item) }
            try await expect(library, signals: false) { try await library.tag(item, "  ") }
            try await expect(library, signals: false) { try await library.untag(item, "absent") }
            try await expect(library, signals: false) { try await library.delete(Item.ID()) }
            try await expect(library, signals: false) { try await library.removeFile(FileID()) }
            try await expect(library, signals: false) { try await library.setVectors([[1, 2]], model: "m", for: item) }
            try await expect(library, signals: false) { try await library.setVectors([], model: "m", for: item) }
            try await expect(library, signals: false) { _ = try await library.items() }
        }
    }

    @Test func everyListenerHearsEveryWrite() async throws {
        try await withLibrary { library, _ in
            var first = await library.updates().makeAsyncIterator()
            var second = await library.updates().makeAsyncIterator()
            #expect(await first.next() != nil)
            #expect(await second.next() != nil)
            for _ in 0..<3 {
                try await library.add()
                #expect(await first.next() != nil)
                #expect(await second.next() != nil)
            }
        }
    }

    @Test func cancellingOneListenerDoesNotSilenceTheNext() async throws {
        try await withLibrary { library, _ in
            let abandoned = await library.updates()
            let listening = Task { for await _ in abandoned {} }
            listening.cancel()
            await listening.value

            try await expect(library, signals: true) { try await library.add() }
        }
    }

    @Test func updatesEndWhenTheLibraryGoesAway() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("river-tests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        var library: Library? = try Library(directory: directory)
        var iterator = await library!.updates().makeAsyncIterator()
        #expect(await iterator.next() != nil)
        library = nil
        #expect(await iterator.next() == nil)
    }
}
