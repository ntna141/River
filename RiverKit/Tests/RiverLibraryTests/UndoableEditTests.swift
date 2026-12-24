import Foundation
import Testing
@testable import RiverLibrary

@Suite struct UndoableEditTests {
    private func edit(_ library: Library, _ id: Item.ID, at date: Date = Date(), _ change: (String) -> String) async throws {
        let state = try #require(try await library.state(of: id))
        try await library.edit(change(state.text), of: id, basedOn: state.version, at: date)
    }

    private func type(_ library: Library, _ id: Item.ID, _ change: (String) -> String) async throws {
        let state = try #require(try await library.state(of: id))
        try await library.save(change(state.text), of: id, basedOn: state.version)
    }

    @Test func editsAreUndoneOneByOneEvenAfterReopening() async throws {
        try await withLibrary { library, directory in
            let id = try await library.add("one two three", kind: .note)
            try await edit(library, id) { $0.replacingOccurrences(of: "two", with: "TWO") }
            try await edit(library, id) { $0.replacingOccurrences(of: "TWO", with: "2") }
            try await edit(library, id) { $0 + "\nfour" }

            let reopened = try Library(directory: directory)
            for (text, left) in [("one 2 three", 2), ("one TWO three", 1), ("one two three", 0)] {
                let undone = try #require(try await reopened.undoEdit(of: id))
                #expect(undone.after == text && undone.left == left)
                #expect(try await reopened.item(id).text == text)
            }
            #expect(try await reopened.undoEdit(of: id) == nil)
        }
    }

    @Test func laterTypingIsKept() async throws {
        try await withLibrary { library, _ in
            let id = try await library.add("alpha beta gamma", kind: .note)
            try await edit(library, id) { $0.replacingOccurrences(of: "beta", with: "WRONG") }
            try await type(library, id) { "Mine. " + $0 + " more" }
            #expect(try await library.undoEdit(of: id)?.after == "Mine. alpha beta gamma more")
        }
    }

    @Test func typingBetweenTwoEditsIsKeptWhenBothAreUndone() async throws {
        try await withLibrary { library, _ in
            let id = try await library.add("alpha beta gamma", kind: .note)
            try await edit(library, id) { $0.replacingOccurrences(of: "beta", with: "WRONG") }
            try await type(library, id) { $0 + " typed" }
            try await edit(library, id) { $0.replacingOccurrences(of: "WRONG", with: "WORSE") }
            #expect(try await library.undoEdit(of: id)?.after == "alpha WRONG gamma typed")
            #expect(try await library.undoEdit(of: id)?.after == "alpha beta gamma typed")
        }
    }

    @Test func typingAfterwardsNeverLeavesAGarbledNote() async throws {
        try await withLibrary { library, _ in
            let id = try await library.add("alpha beta gamma", kind: .note)
            try await edit(library, id) { $0.replacingOccurrences(of: "beta", with: "one") }
            try await edit(library, id) { $0.replacingOccurrences(of: "one", with: "two") }
            try await type(library, id) { $0 + " typed" }
            let undone = try #require(try await library.undoEdit(of: id))
            #expect(undone.after == "alpha one gamma typed" && undone.left == 0)
            #expect(try await library.undoEdit(of: id) == nil)
            #expect(try await library.item(id).text == "alpha one gamma typed")
        }
    }

    @Test func aLargeRewriteIsUndone() async throws {
        try await withLibrary { library, _ in
            let first = bulk(200)
            let id = try await library.add(first, kind: .note)
            for _ in 0..<4 { try await type(library, id) { _ in bulk(200) } }
            let before = try await library.item(id).text
            try await edit(library, id) { _ in bulk(200) }
            #expect(try await library.undoEdit(of: id)?.after == before)
        }
    }

    @Test func unchangedTextTypingAndOldEditsAreNotKept() async throws {
        try await withLibrary { library, directory in
            let id = try await library.add("text", kind: .note)
            try await edit(library, id) { $0 }
            try await type(library, id) { $0 + "!" }
            #expect(try await library.undoEdit(of: id) == nil)

            for number in 0..<15 { try await edit(library, id) { $0 + "\(number)" } }
            #expect(try rows(directory, in: "undoable_edits") == UndoableEdits.keptPerItem)
            try await library.deleteExpired(at: Date().addingTimeInterval(UndoableEdits.keptFor + 60))
            #expect(try rows(directory, in: "undoable_edits") == 0)

            try await edit(library, id) { $0 + "x" }
            try await library.delete(id)
            #expect(try rows(directory, in: "undoable_edits") == 0)
        }
    }

    @Test func aTrashedItemIsNotEdited() async throws {
        try await withLibrary { library, _ in
            let id = try await library.add("text", kind: .note)
            let state = try #require(try await library.state(of: id))
            try await library.trash([id])
            await #expect(throws: LibraryError.self) { try await library.edit("other", of: id, basedOn: state.version) }
        }
    }
}
