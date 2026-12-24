#if os(macOS)
import Foundation
import RiverLibrary
import Testing
import UniformTypeIdentifiers
@testable import RiverCLI

@Suite struct CLIReadingTests {
    private static let chart = """
        <svg viewBox="0 0 9 9"><title>Cache &amp; cost</title><path d="M0 0 L9 9"/><g><svg x="1"><text x="2">55%</text></svg></g></svg>
        """
    private static let shown = "[chart: Cache & cost 55%]"

    private func lines(_ reply: CLIReply) -> [String] {
        reply.output.split(separator: "\n").map(String.init)
    }

    @Test func chartCodeIsShortenedAndTheNoteIsUntouched() async throws {
        try await withDesk { desk in
            let code = String(repeating: "QUJD", count: 50)
            let text = "Before 👩‍👩‍👧\n\(Self.chart)\nMiddle ![](data:image/png;base64,\(code)) \(Self.chart) after <svg></svg> end"
            let id = try await desk.library.add(text, kind: .note)
            let short = await desk.run("show", id.rawValue)
            let expected = "Before 👩‍👩‍👧\n\(Self.shown)\nMiddle ![](data:image/png;base64,…) \(Self.shown) after [chart] end\n"
            #expect(short.output.hasSuffix("\n\n" + expected))
            #expect(short.error.contains("--raw"))
            let raw = await desk.run("show", id.rawValue, "--raw")
            #expect(raw.output.hasSuffix("\n\n\(text)\n") && raw.error.isEmpty)
            #expect(try await desk.text(id) == text)

            let edit = await desk.run("edit", id.rawValue, "--old", Self.shown, "--new", "x")
            #expect(edit.status == 1 && edit.error.contains("--raw"))
            #expect(await desk.run("edit", id.rawValue, "--old", "after", "--new", "later").status == 0)
            #expect(try await desk.text(id) == text.replacing("after", with: "later"))
        }
    }

    @Test(arguments: ["a < b > c", "<svg never closed", "<svgfoo></svgfoo>", "x;base64,short", ""])
    func otherTextIsLeftAlone(_ text: String) {
        let readable = ReadableText(text)
        #expect(readable.text == text && !readable.isShortened)
    }

    @Test func everyPlaceOutsideAChartKeepsItsCharacter() {
        let raw = "é👩‍👩‍👧 one \(Self.chart) two \(Self.chart)\(Self.chart) three"
        let readable = ReadableText(raw)
        for word in ["one", "two", "three"] {
            let from = raw.range(of: word)!.lowerBound.utf16Offset(in: raw)
            #expect(readable.offset(ofRaw: from) == readable.text.range(of: word)!.lowerBound.utf16Offset(in: readable.text), "\(word)")
        }
        let inside = raw.range(of: "M0 0")!.lowerBound.utf16Offset(in: raw)
        #expect(readable.offset(ofRaw: inside) == readable.text.range(of: "[chart")!.lowerBound.utf16Offset(in: readable.text))
        #expect(readable.offset(ofRaw: raw.utf16.count) == readable.text.utf16.count)
    }

    @Test func findListsEveryMatchWithAPositionThatWorks() async throws {
        try await withDesk { desk in
            let filler = (0..<1500).map { "filler line number \($0) 👩‍👩‍👧" }.joined(separator: "\n")
            let note = "Cache rate one\n\(Self.chart)\n\(filler)\nthe CACHE RATE two\n\(Self.chart)\n\(filler)\n\(Self.chart) cache rate three"
            let page = Attachment(
                name: "cache rate.png", type: UTType.png.identifier, contents: try desk.image(), text: "\(Self.chart)\ncache rate four"
            )
            let id = try await desk.library.add(note, kind: .note, attaching: page).item
            let reply = await desk.run("find", CLIOutput.short(id), "cache", "rate")
            #expect(reply.status == 0 && reply.error == "4 matches.\n")
            let found = lines(reply)
            try #require(found.count == 4, "\(reply.output)")
            for (line, word) in zip(found, ["one", "two", "three", "four"]) {
                let match = try #require(line.firstMatch(of: #/^ {10}(note|captured text), --from ([0-9]+): (.+)$/#), "\(line)")
                #expect(match.1 == (word == "four" ? "captured text" : "note") && match.3.contains(word) && !match.3.contains("<"))
                let shown = await desk.run("show", id.rawValue, "--from", String(match.2))
                let body = try #require(shown.output.range(of: "\n\n")).upperBound
                #expect(shown.output[body...].prefix(60).contains(word), "\(word)")
            }

            let some = await desk.run("find", id.rawValue, "cache rate", "--limit", "3")
            #expect(lines(some).count == 3 && some.error.hasPrefix("Showed 3 of 4 matches."))
            let none = await desk.run("find", id.rawValue, "zebra")
            #expect(none.status == 0 && none.output.isEmpty && none.error == "Nothing found.\n")
            let short = try await desk.library.add("a leek", kind: .note)
            let one = await desk.run("find", short.rawValue, "LEEK")
            #expect(one.output == "          note: a leek\n" && one.error == "1 match.\n")
        }
    }

    @Test func searchSnippetsHoldNoChartCode() async throws {
        try await withDesk { desk in
            try await desk.library.add("\(Self.chart) leek soup \(Self.chart)", kind: .note)
            for arguments in [["search", "leek"], ["search", "--exact", "leek soup"], ["search", "--exact", "cache &amp; cost"]] {
                let output = await desk.command.reply(to: CLIRequest(arguments: arguments)).output
                #expect(output.contains("note: \(Self.shown) leek soup \(Self.shown)"), "\(output)")
            }
        }
    }

    @Test func totalsCountEverythingThatFits() async throws {
        try await withDesk { desk in
            var ids: [Item.ID] = []
            for number in 0..<6 {
                ids.append(try await desk.library.add(
                    "leek \(number)", tags: number < 5 ? ["food"] : [], kind: .note, at: Date(timeIntervalSince1970: Double(number) * 86_400)
                ))
            }
            try await desk.library.pin(ids[0])
            #expect(await desk.run("list").error == "6 items.\n")
            #expect(await desk.run("list", "--limit", "6").error == "6 items.\n")
            #expect(await desk.run("list", "--untagged").error == "1 item.\n")
            #expect(await desk.run("list", "--on", "2020").error == "Nothing found.\n")
            let first = await desk.run("list", "--tag", "food", "--limit", "2")
            #expect(first.error == "Showed 2 of 5 items. For more, add --before \(CLIOutput.short(ids[4])).\n")
            let second = await desk.run("list", "--tag", "food", "--limit", "2", "--before", ids[4].rawValue)
            #expect(second.error.hasPrefix("Showed 2 of 3 items."))
            #expect(await desk.run("list", "--tag", "food", "--limit", "2", "--before", ids[2].rawValue).error == "1 item.\n")

            #expect(await desk.run("search", "--exact", "leek").error == "6 items.\n")
            let some = await desk.run("search", "--exact", "leek", "--tag", "food", "--limit", "2")
            #expect(lines(some).filter { !$0.hasPrefix(" ") }.count == 2 && some.error.hasPrefix("Showed 2 of 5 items."))
            try await desk.library.trash([ids[1]])
            #expect(await desk.run("list", "--trashed").error == "1 item.\n")
            #expect(await desk.run("search", "--exact", "leek").error == "5 items.\n")
        }
    }
}
#endif
