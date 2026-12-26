#if os(macOS)
import Foundation
import RiverLibrary
import Testing
@testable import RiverCLI

@Suite(.timeLimit(.minutes(1))) struct CLIPictureTests {
    private func names(_ desk: Desk, _ id: Item.ID) async throws -> [String] {
        try await desk.library.files(of: id).map(\.name)
    }

    @Test func aNewNoteHoldsItsPictures() async throws {
        try await withDesk { desk in
            let (first, second) = (try desk.image(), try desk.image(width: 60))
            let spaced = desk.directory.appendingPathComponent("My chart (1).png")
            try FileManager.default.moveItem(at: second, to: spaced)
            let typed = "# Results\n\n![Before](\(first.path) \"Old\")\n\ntext\n\n![](\(spaced.path))\n![](\(first.path))\n![](https://a.com/b.png)\n"
            let reply = try await desk.relay(["new", "-", "--tag", "work"], input: typed)
            #expect(reply.status == 0 && reply.error.isEmpty)
            let item = try #require(try await desk.library.items().first)
            let names = try await names(desk, item.id)
            #expect(names.count == 2 && Set(names).count == 2 && item.kind == .note && item.tags == ["work"])
            #expect(item.text == "# Results\n\n![Before](\(names[0]) \"Old\")\n\ntext\n\n![](\(names[1]))\n![](\(names[0]))\n![](https://a.com/b.png)")
            for file in try await desk.library.files(of: item.id) {
                #expect(try await desk.library.thumbnail(of: file.id, maxSide: 100) != nil)
            }
            #expect(FileManager.default.fileExists(atPath: first.path))
        }
    }

    @Test func picturesAreAppendedAndEditedIn() async throws {
        try await withDesk { desk in
            let id = try await desk.library.add("Start\nHERE", kind: .note)
            let picture = try desk.image()
            #expect(try await desk.relay(["append", id.rawValue, "![](\(picture.path))"]).status == 0)
            let first = try #require(try await names(desk, id).first)
            #expect(try await desk.text(id) == "Start\nHERE\n![](\(first))")

            let edited = try await desk.relay(["edit", id.rawValue, "--old", "HERE", "--new", "![](<\(picture.path)>) and ![](\(first))"])
            #expect(edited.status == 0)
            let second = try #require(try await names(desk, id).last)
            #expect(try await names(desk, id).count == 2 && first != second)
            #expect(try await desk.text(id) == "Start\n![](\(second)) and ![](\(first))\n![](\(first))")

            #expect(try await desk.relay(["undo", id.rawValue]).status == 0)
            #expect(try await desk.text(id) == "Start\nHERE\n![](\(first))")
        }
    }

    @Test func aWrongPathSavesNothing() async throws {
        try await withDesk { desk in
            let good = try desk.image().path
            let fake = desk.directory.appendingPathComponent("fake.png")
            try Data("not a picture".utf8).write(to: fake)
            let id = try await desk.library.add("Note", kind: .note)
            for (path, reason) in [("/gone/chart.png", "no picture at /gone/chart.png"), ("missing-chart.png", "no picture"), (fake.path, "not a picture")] {
                for command in [["new"], ["append", id.rawValue], ["edit", id.rawValue, "--old", "Note", "--new"]] {
                    let reply = try await desk.relay(command + ["![](\(good)) ![](\(path))"])
                    #expect(reply.status == 1 && reply.error.contains(reason), "\(command[0]) \(path)")
                }
            }
            #expect(try await desk.relay(["edit", id.rawValue, "--old", "Nothing", "--new", "![](\(good))"]).status == 1)
            #expect(try await desk.library.items().count == 1)
            #expect(try await desk.text(id) == "Note")
            #expect(try await names(desk, id).isEmpty)
        }
    }

    @Test func aBrokenPictureAlreadyInTheNoteDoesNotBlockAnEdit() async throws {
        try await withDesk { desk in
            let id = try await desk.library.add("![](old.png) words", kind: .note)
            #expect(try await desk.relay(["edit", id.rawValue, "--old", "![](old.png) words", "--new", "![](old.png) new"]).status == 0)
            #expect(try await desk.text(id) == "![](old.png) new")
        }
    }

    @Test func picturesAddedAtTheSameTimeKeepTheirOwnNames() async throws {
        try await withDesk { desk in
            let id = try await desk.library.add("Start", kind: .note)
            let paths = try (0..<10).map { try desk.image(width: 20 + $0).path }
            await withTaskGroup(of: Void.self) { group in
                for path in paths {
                    group.addTask {
                        let request = CLIRequest(arguments: ["append", id.rawValue, "![](\(path))"], files: [CLIFile(name: path, copy: URL(filePath: path))])
                        #expect(await desk.command.reply(to: request).status == 0)
                    }
                }
            }
            let (names, text) = (try await names(desk, id), try await desk.text(id))
            #expect(Set(names).count == 10 && names.allSatisfy { text.contains("![](\($0))") })
        }
    }

    @Test(arguments: [
        ("![](a.png)", ["a.png"]), ("![x](~/b c (1).png \"t\") ![](<d e.png>)", ["~/b c (1).png", "d e.png"]),
        ("![](file:///a%20b.png) ![](https://x.y/a.png) ![](data:image/png;base64,AA==) ![](//x.y/a.png) ![]() [no](c.png)", ["file:///a%20b.png"]),
        ("`![](a.png)` ``![](`b.png)`` ![](c.png)", ["c.png"]),
        ("```md\n![](a.png)\n```\n![](b.png)\n~~~\n![](c.png)\n```\n~~~\n  ````\n```\n![](d.png)\n  ````\n![](e.png)", ["b.png", "e.png"]),
        ("```one line``` ![](a.png)\n![](a.png)", ["a.png"]), ("a lone ` tick ![](a.png)", ["a.png"]),
    ]) func onlyPathsOutsideCodeCount(_ text: String, _ paths: [String]) {
        #expect(CLIPictures(in: text).paths == paths)
        #expect(CLIPictures(in: text).text(naming: [:]) == text)
    }

    @Test func pathsAreFoundHoweverTheyAreWritten() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("river é \(UUID().uuidString).png")
        try Data([1]).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        for path in [file.path, file.path.replacingOccurrences(of: " ", with: "%20"), file.absoluteString] {
            #expect(CLIPictures.file(at: path)?.path == file.path)
        }
        #expect(CLIPictures.file(at: "~") == nil && CLIPictures.file(at: file.path + "x") == nil)
    }
}
#endif
