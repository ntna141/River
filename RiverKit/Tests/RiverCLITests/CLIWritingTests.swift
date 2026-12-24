#if os(macOS)
import Foundation
import RiverLibrary
import Testing
import UniformTypeIdentifiers
@testable import RiverCLI

@Suite struct CLIWritingTests {
    @Test func newAddsATaggedNoteAndPrintsIt() async throws {
        try await withDesk { desk in
            let reply = await desk.run("new", "Buy", "leeks", "--tag", "#Food", "--tag", "to do")
            #expect(reply.status == 0 && reply.output.contains("Buy leeks  #food  #to do"))
            let item = try #require(try await desk.library.items().first)
            #expect(item.text == "Buy leeks" && item.kind == .note && item.tags == ["food", "to do"])
            #expect(reply.output.hasPrefix(CLIOutput.short(item.id)))

            let typed = "# Soup\n\n- 'leeks' & \"potatoes\"\n- $5 👩‍👩‍👧\n"
            #expect(await desk.type(typed + "\n", "new", "-").status == 0)
            #expect(try await desk.library.items().contains { $0.text == typed })
        }
    }

    @Test func editReplacesOneExactMatch() async throws {
        try await withDesk { desk in
            let id = try await desk.library.add("# Soup\n\ntwo leeks\ntwo potatoes", kind: .note)
            let edited = await desk.run("edit", id.rawValue, "--old", "leeks", "--new", "big leeks")
            #expect(edited.output.hasSuffix("  Soup\n          two big leeks\n"))
            #expect(await desk.run("edit", id.rawValue, "--old", "two big leeks", "--new", "three leeks").status == 0)
            #expect(try await desk.text(id) == "# Soup\n\nthree leeks\ntwo potatoes")

            #expect(await desk.type("one\n- 'big' leek\n", "edit", id.rawValue, "--old", "three leeks", "--new", "-").status == 0)
            #expect(try await desk.text(id) == "# Soup\n\none\n- 'big' leek\ntwo potatoes")

            #expect(await desk.run("edit", id.rawValue, "--old", "\ntwo potatoes", "--new", "").status == 0)
            #expect(try await desk.text(id) == "# Soup\n\none\n- 'big' leek")
        }
    }

    @Test func anUnclearEditChangesNothing() async throws {
        try await withDesk { desk in
            let id = try await desk.library.add("tea, tea, coffee", kind: .note)
            let several = await desk.run("edit", id.rawValue, "--old", "tea", "--new", "milk")
            #expect(several.status == 1 && several.error.contains("2 times"))
            #expect(await desk.run("edit", id.rawValue, "--old", "Coffee", "--new", "milk").status == 1)
            #expect(await desk.type("", "edit", id.rawValue, "--old", "coffee", "--new", "-").status == 2)
            #expect(try await desk.text(id) == "tea, tea, coffee")

            #expect(await desk.run("edit", id.rawValue, "--old", "tea", "--new", "milk", "--all").status == 0)
            #expect(try await desk.text(id) == "milk, milk, coffee")
        }
    }

    @Test func capturedTextIsNeverEdited() async throws {
        try await withDesk { desk in
            let added = try await desk.library.add(
                "My note", kind: .link,
                attaching: Attachment(name: "a.png", type: UTType.png.identifier, contents: try desk.image(), text: "Page words")
            )
            let reply = await desk.run("edit", added.item.rawValue, "--old", "Page words", "--new", "Mine")
            #expect(reply.status == 1 && reply.error.contains("Captured text"))
            #expect(try await desk.library.text(of: added.file) == [0: "Page words"])
        }
    }

    @Test func appendStartsOnANewLine() async throws {
        try await withDesk { desk in
            let id = try await desk.library.add("- a", kind: .note)
            #expect(await desk.run("append", id.rawValue, "- b").output.hasSuffix("  - a\n          - b\n"))
            #expect(await desk.type("- c\n- d\n\n", "append", id.rawValue, "-").status == 0)
            #expect(await desk.run("append", id.rawValue, "- e").status == 0)
            #expect(try await desk.text(id) == "- a\n- b\n- c\n- d\n- e")
        }
    }

    @Test func appendsAtTheSameTimeAllSurvive() async throws {
        try await withDesk { desk in
            let id = try await desk.library.add("start", kind: .note)
            await withTaskGroup(of: Void.self) { group in
                for number in 0..<20 {
                    group.addTask { #expect(await desk.run("append", id.rawValue, "<\(number)>").status == 0) }
                }
            }
            let text = try await desk.text(id)
            for number in 0..<20 {
                #expect(text.contains("<\(number)>"))
            }
        }
    }

    @Test func aLongNoteIsEditedInPlace() async throws {
        try await withDesk { desk in
            let long = (0..<40_000).map { "line \($0) of this note é" }.joined(separator: "\n")
            let id = try await desk.library.add(long, kind: .note)
            let started = ContinuousClock.now
            #expect(await desk.run("edit", id.rawValue, "--old", "line 20000 of", "--new", "LINE of").status == 0)
            #expect(ContinuousClock.now - started < .seconds(10))
            #expect(try await desk.text(id) == long.replacingOccurrences(of: "line 20000 of", with: "LINE of"))
        }
    }

    @Test func tagsAreAddedAndRemoved() async throws {
        try await withDesk { desk in
            let id = try await desk.library.add("Note", tags: ["old"], kind: .note)
            let tagged = await desk.run("tag", id.rawValue, "#New", "old", "Two words")
            #expect(tagged.output.contains("#new  #old  #two words"))
            #expect(tagged.error.contains("Created the tag new.") && !tagged.error.contains("Created the tag old."))
            let left = await desk.run("untag", id.rawValue, "new", "#old", "never there")
            #expect(left.status == 0 && left.output.contains("#two words") && !left.output.contains("#old"))
            #expect(try await desk.library.item(id).tags == ["two words"])
        }
    }

    @Test func trashedItemsAreListedAndRestored() async throws {
        try await withDesk { desk in
            let first = try await desk.library.add("First", tags: ["a"], kind: .note)
            let second = try await desk.library.add("Second", kind: .note)
            let before = try await desk.library.item(first)

            #expect(await desk.run("trash", first.rawValue, "zzz").status == 1)
            #expect(try await desk.library.trashed().isEmpty)

            let trashed = await desk.run("trash", first.rawValue, second.rawValue, first.rawValue)
            #expect(trashed.status == 0 && trashed.output.split(separator: "\n").count == 2)
            #expect(await desk.run("list").output.isEmpty)
            #expect(await desk.run("list", "--trashed").output.contains("First"))
            #expect(await desk.run("edit", first.rawValue, "--old", "First", "--new", "x").status == 1)
            #expect(await desk.run("append", first.rawValue, "x").status == 1)

            #expect(await desk.run("restore", first.rawValue).status == 0)
            #expect(try await desk.library.item(first) == before)
            #expect(await desk.run("restore", first.rawValue).error.contains("Recently Deleted"))
            #expect(await desk.run("list", "--trashed").output.contains("Second"))
        }
    }
}
#endif
