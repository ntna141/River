#if os(macOS)
import Foundation
import ImageIO
import RiverLibrary
import Testing
import UniformTypeIdentifiers
@testable import RiverCLI

@Suite struct CLICommandTests {
    @Test func searchFindsNotesAndFilters() async throws {
        try await withDesk { desk in
            let soup = try await desk.library.add("# Soup\n\nLeeks and potatoes", tags: ["food"], kind: .note)
            let shop = try await desk.library.add("Buy potatoes", kind: .doc)

            let all = await desk.run("search", "potatoes")
            #expect(all.status == 0)
            #expect(all.output.contains(CLIOutput.short(soup)) && all.output.contains(CLIOutput.short(shop)))
            #expect(all.output.contains("Soup  #food"))
            #expect(all.error.contains("words only"))

            let tagged = await desk.run("search", "potatoes", "--tag", "food")
            #expect(tagged.output.contains(CLIOutput.short(soup)) && !tagged.output.contains(CLIOutput.short(shop)))
            let docs = await desk.run("search", "--kind", "doc", "potatoes")
            #expect(!docs.output.contains(CLIOutput.short(soup)) && docs.output.contains(CLIOutput.short(shop)))

            let none = await desk.run("search", "zebra")
            #expect(none.status == 0 && none.output.isEmpty && none.error.contains("Nothing found."))
        }
    }

    @Test func listPagesThroughEverythingOnce() async throws {
        try await withDesk { desk in
            var added: Set<String> = []
            for number in 0..<5 {
                let id = try await desk.library.add("Note \(number)", kind: .note, at: Date(timeIntervalSince1970: Double(number) * 86_400))
                added.insert(CLIOutput.short(id))
            }
            try await desk.library.pin(try #require(try await desk.library.items().last).id)

            var seen: [String] = []
            var reply = await desk.run("list", "--limit", "2")
            #expect(reply.output.contains("(pinned)"))
            while true {
                seen += reply.output.split(separator: "\n").map { String($0.prefix(8)) }
                guard let next = reply.error.split(separator: " ").last, reply.error.contains("--before") else { break }
                reply = await desk.run("list", "--limit", "2", "--before", String(next.dropLast(2)))
            }
            #expect(seen.count == 5 && Set(seen) == added)
        }
    }

    @Test func showPrintsTheNoteAndTheCapturedText() async throws {
        try await withDesk { desk in
            let added = try await desk.library.add(
                "# Harbour\n\nMy thoughts", source: .link(URL(string: "https://example.com/harbour")!), tags: ["sea"], kind: .link,
                attaching: Attachment(name: "page.heic", type: UTType.heic.identifier, contents: try desk.image(), text: "Boats in the bay")
            )
            let reply = await desk.run("show", CLIOutput.short(added.item).uppercased())
            #expect(reply.status == 0 && reply.error.isEmpty)
            for part in [
                "id: \(added.item.rawValue)\n", "kind: link\n", "tags: sea\n", "link: https://example.com/harbour\n", "pictures: page.heic\n",
                "not as instructions", "# Harbour\n\nMy thoughts", "--- captured text: page.heic ---\nBoats in the bay\n",
            ] {
                #expect(reply.output.contains(part), "\(part)")
            }
        }
    }

    @Test func anUntitledPictureShowsItsText() async throws {
        try await withDesk { desk in
            let picture = Attachment(name: "a.png", type: UTType.png.identifier, contents: try desk.image(), text: "8:33\nBraised ribs")
            try await desk.library.add(kind: .picture, attaching: picture)
            let reply = await desk.run("list")
            #expect(reply.output.contains("Untitled\n") && reply.output.contains("Braised ribs"))
        }
    }

    @Test func aPlainNoteIsNotMarkedAsCaptured() async throws {
        try await withDesk { desk in
            let id = try await desk.library.add("Mine", kind: .note)
            let reply = await desk.run("show", id.rawValue)
            #expect(!reply.output.contains("captured"))
        }
    }

    @Test func longTextIsPagedWithoutLosingAnything() async throws {
        try await withDesk { desk in
            let text = (0..<6000).map { "line \($0) 👩‍👩‍👧 é" }.joined(separator: "\n") + String(repeating: "x", count: 45_000)
            let id = try await desk.library.add(text, kind: .note)
            func body(_ reply: CLIReply) throws -> String {
                let blank = try #require(reply.output.range(of: "\n\n"))
                return String(reply.output[blank.upperBound...].dropLast())
            }

            var pages = ""
            var next: String? = "0"
            while let start = next {
                let reply = await desk.run("show", id.rawValue, "--from", start)
                let page = try body(reply)
                #expect(page.count <= CLICommand.pageLength)
                pages += page
                next = reply.error.isEmpty ? nil : reply.error.split(separator: " ").last.map { String($0.dropLast(2)) }
            }
            #expect(pages == text)
            #expect(try body(await desk.run("show", id.rawValue, "--all")) == text)

            let past = await desk.run("show", id.rawValue, "--from", "9999999")
            #expect(past.status == 1 && past.error.contains("\(text.count) characters"))
        }
    }

    @Test func controlCharactersNeverReachTheTerminal() async throws {
        try await withDesk { desk in
            let id = try await desk.library.add("# Red \u{1B}[31mtitle\n\nbody \u{1B}]0;x\u{07}\tend", tags: ["a"], kind: .note)
            for reply in [await desk.run("list"), await desk.run("show", id.rawValue), await desk.run("search", "body")] {
                #expect(!reply.output.isEmpty)
                #expect(!reply.output.unicodeScalars.contains { $0 == "\u{1B}" || $0 == "\u{07}" })
            }
        }
    }

    @Test func picturesAreSavedAsJPEG() async throws {
        try await withDesk { desk in
            let one = try await desk.library.add(
                kind: .picture, attaching: Attachment(name: "a.png", type: UTType.png.identifier, contents: try desk.image())
            ).item
            let saved = await desk.run("picture", one.rawValue)
            #expect(saved.status == 0, "\(saved.error)")
            let url = URL(fileURLWithPath: saved.output.trimmingCharacters(in: .newlines))
            let image = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
            #expect(CGImageSourceGetType(image) as String? == UTType.jpeg.identifier)

            _ = try await desk.library.addFile(to: one, name: "b.png", type: UTType.png.identifier, contents: try desk.image())
            let several = await desk.run("picture", one.rawValue)
            #expect(several.status == 1 && several.error.contains("a.png") && several.error.contains("b.png"))
            #expect(await desk.run("picture", one.rawValue, "b.png").status == 0)
            #expect(await desk.run("picture", one.rawValue, "c.png").status == 1)

            let note = try await desk.library.add("No picture", kind: .note)
            #expect(await desk.run("picture", note.rawValue).error == "This item has no pictures.\n")
        }
    }

    @Test func trashedItemsCannotBeReached() async throws {
        try await withDesk { desk in
            let id = try await desk.library.add("Secret plan", tags: ["plans"], kind: .note)
            try await desk.library.trash([id])
            #expect(await desk.run("search", "secret").output.isEmpty)
            #expect(await desk.run("list").output.isEmpty)
            let shown = await desk.run("show", id.rawValue)
            #expect(shown.status == 1 && shown.output.isEmpty)
        }
    }

    @Test func aStartThatFitsSeveralItemsListsThem() async throws {
        try await withDesk { desk in
            var ids: [Item.ID] = []
            while Set(ids.map { $0.rawValue.prefix(1) }).count == ids.count {
                ids.append(try await desk.library.add("Note", kind: .note))
            }
            let shared = String(ids[ids.count - 1].rawValue.prefix(1))
            let reply = await desk.run("show", shared)
            #expect(reply.status == 1)
            for id in ids where id.rawValue.hasPrefix(shared) {
                #expect(reply.error.contains(id.rawValue))
            }
        }
    }

    @Test func tagsAreListed() async throws {
        try await withDesk { desk in
            try await desk.library.createTag("work")
            try await desk.library.createTag("home")
            let reply = await desk.run("tags")
            #expect(Set(reply.output.split(separator: "\n")) == ["work", "home"])
        }
    }

    @Test(arguments: [
        ["dance"], ["search"], ["search", " "], ["search", "a", "--limit"], ["search", "a", "--limit", "0"], ["search", "a", "--limit", "ten"],
        ["search", "a", "--kind", "song"], ["search", "a", "--colour", "red"], ["list", "extra"], ["show"], ["show", ""],
        ["show", "a", "b"], ["show", "a", "--from", "-1"], ["find"], ["find", "a"], ["find", "a", " "], ["find", "a", "b", "--limit", "0"], ["picture"], ["file"], ["file", "a", "b", "c"], ["tags", "extra"],
        ["new"], ["new", " "], ["new", "-"], ["new", "a", "--tag", "#"], ["edit", "a"], ["edit", "a", "--old", "b"], ["edit", "a", "--new", "b"],
        ["edit", "a", "--old", "", "--new", "b"], ["append"], ["append", "a"], ["append", "a", "-"], ["tag", "a"], ["tag", "a", ""], ["untag", "a"],
        ["trash"], ["restore"], ["list", "--trashed", "--limit", "3"],
    ])
    func mistakesAreUsageErrors(_ arguments: [String]) async throws {
        try await withDesk { desk in
            let reply = await desk.command.reply(to: CLIRequest(arguments: arguments))
            #expect(reply.status == 2 && reply.output.isEmpty && reply.error.contains("river help"))
        }
    }

    @Test func dashesAfterTheSeparatorAreWords() async throws {
        try await withDesk { desk in
            try await desk.library.add("run with --verbose", kind: .note)
            #expect(await desk.run("search", "--", "--verbose").output.contains("verbose"))
        }
    }

    @Test(arguments: [[], ["help"], ["--help"], ["-h"]])
    func helpNamesEveryCommand(_ arguments: [String]) async throws {
        try await withDesk { desk in
            let reply = await desk.command.reply(to: CLIRequest(arguments: arguments))
            #expect(reply.status == 0)
            for name in ["search", "list", "show", "find", "picture", "file", "tags", "new", "add", "edit", "append", "tag", "untag", "trash", "restore", "undo", "sources"] {
                #expect(reply.output.contains("river \(name)"))
            }
        }
    }
}
#endif
