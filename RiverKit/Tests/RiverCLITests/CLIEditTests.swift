#if os(macOS)
import Foundation
import RiverLibrary
import Testing
import UniformTypeIdentifiers
@testable import RiverCLI

@Suite struct CLIEditTests {
    @Test(arguments: [
        ("She said “hi” to Bob — twice.", "said \"hi\" to Bob - twice", "said \"hi\" to Jim - twice", "She said “hi” to Jim — twice."),
        ("It’s fine", "It's fine", "It's great", "It’s great"),
        ("one  \ntwo\t\nthree", "one\ntwo\nthree", "one\ntwo\n3", "one  \ntwo\t\n3"),
        ("a\u{00A0}b\u{202F}c", "a b c", "a b d", "a\u{00A0}b\u{202F}d"),
        ("the ﬁnal oﬃce", "final office", "final offices", "the ﬁnal oﬃces"),
        ("wait… what", "wait... what", "wait... who", "wait… who"),
        ("zero\u{200B}width text", "zerowidth", "zero", "zero\u{200B} text"),
        ("line\r\nnext “x”", "line\nnext \"x\"", "", ""),
        ("‘a’ b ‘a’", "b 'a'", "c 'a'", "‘a’ c ‘a’"),
        ("👩‍👩‍👧 – é", "👩‍👩‍👧 - é", "👩‍👩‍👧 - è", "👩‍👩‍👧 – è"),
        ("“a”", "\"a\"", "\"a\" b", "“a” b"),
        ("“a”", "\"a\"", "x \"a\"", "x “a”"),
    ])
    func looseMatchesChangeOnlyWhatDiffers(_ note: String, _ old: String, _ new: String, _ expected: String) throws {
        let edit = try CLIEdit(note, replacing: old, with: new, everywhere: false)
        #expect(edit.text == expected && edit.isLoose)
        #expect(Array(edit.text.unicodeScalars) == Array(expected.unicodeScalars))
    }

    @Test func anExactMatchComesFirst() throws {
        let edit = try CLIEdit("\"a\" and “a”", replacing: "\"a\"", with: "b", everywhere: false)
        #expect(edit.text == "b and “a”" && !edit.isLoose)
    }

    @Test func looseMatchesMustBeUniqueToo() throws {
        #expect(throws: CLIFailure.self) { try CLIEdit("“a” ‟a”", replacing: "\"a\"", with: "b", everywhere: false) }
        #expect(try CLIEdit("“a” ‟a”", replacing: "\"a\"", with: "b", everywhere: true).text == "b b")
    }

    @Test(arguments: ["Hello", "hello  world", "ﬁ", "  ", "", "helo"])
    func realDifferencesAreNotForgiven(_ old: String) {
        #expect(throws: CLIFailure.self) { try CLIEdit("hello world", replacing: old, with: "x", everywhere: false) }
    }

    @Test func undoRestoresTheNoteAndSaysWhatIsLeft() async throws {
        try await withDesk { desk in
            let id = try await desk.library.add("“two” leeks", kind: .note)
            let edited = await desk.run("edit", id.rawValue, "--old", "\"two\" leeks", "--new", "\"three\" leeks")
            #expect(edited.output.contains("          “three” leeks\n") && edited.error.contains("no exact match"))
            #expect(await desk.run("append", id.rawValue, "salt").status == 0)
            let first = await desk.run("undo", id.rawValue)
            #expect(first.status == 0 && first.error.contains("undone: 1."))
            #expect(try await desk.text(id) == "“three” leeks")
            #expect(await desk.run("undo", id.rawValue).output.contains("          “two” leeks\n"))
            #expect(await desk.run("undo", id.rawValue).status == 1)
        }
    }

    @Test func aLongNoteIsEditedLooselyInTime() throws {
        let long = (0..<40_000).map { "line \($0) of “this” note é" }.joined(separator: "\n")
        let started = ContinuousClock.now
        let edit = try CLIEdit(long, replacing: "line 20000 of \"this\"", with: "line 20000 of \"that\"", everywhere: false)
        #expect(edit.text == long.replacingOccurrences(of: "line 20000 of “this”", with: "line 20000 of “that”"))
        #expect(ContinuousClock.now - started < .seconds(20))
    }

    @Test func searchSaysWhereItMatched() async throws {
        try await withDesk { desk in
            let filler = (0..<4000).map { "filler \($0) 👩‍👩‍👧 é" }.joined(separator: "\n")
            let image = try desk.image()
            let added = try await desk.library.add(
                "Intro\n" + filler + "\nThe zebra sleeps", source: .app(name: "Chrome", bundleID: nil, window: "Quokka page", url: nil), kind: .doc,
                attaching: Attachment(name: "a.png", type: UTType.png.identifier, contents: image, text: filler + "\nA walrus sings")
            )
            for (word, label, line) in [("zebra", "note", "The zebra"), ("walrus", "captured text", "A walrus")] {
                for search in [["search", word], ["search", "--exact", word]] {
                    let reply = await desk.command.reply(to: CLIRequest(arguments: search))
                    let match = try #require(reply.output.firstMatch(of: #/\n {10}(.+), --from ([0-9]+): /#), "\(reply.output)")
                    #expect(match.1 == label)
                    let shown = await desk.run("show", added.item.rawValue, "--from", String(match.2))
                    let body = try #require(shown.output.components(separatedBy: "\n\n").dropFirst().first)
                    #expect(body.prefix(400).contains(line), "\(search)")
                }
            }
            #expect(await desk.run("search", "--exact", "quokka").output.contains("          title: Quokka page\n"))

            let short = try await desk.library.add("tiny giraffe", source: .link(URL(string: "https://okapi.org/a")!), kind: .link)
            #expect(await desk.run("search", "giraffe").output.contains("          note: tiny giraffe\n"))
            #expect(await desk.run("search", "--exact", "okapi.org").output.contains("          link: https://okapi.org/a\n"))
            #expect(await desk.run("list").output.contains(CLIOutput.short(short)))
        }
    }
}
#endif
