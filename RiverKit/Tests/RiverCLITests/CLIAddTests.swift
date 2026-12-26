#if os(macOS)
import Foundation
import RiverLibrary
import Testing
@testable import RiverCLI

@Suite(.timeLimit(.minutes(1))) struct CLIAddTests {
    private func write(_ text: String, _ name: String, in desk: Desk) throws -> URL {
        let file = desk.directory.appendingPathComponent(name)
        try Data(text.utf8).write(to: file)
        return file
    }

    private func add(_ desk: Desk, _ arguments: [String], input: String = "", isOn: Bool = true) async throws -> CLIReply {
        let socket = FileManager.default.temporaryDirectory.appendingPathComponent("river-\(UUID().uuidString.prefix(8)).sock")
        let typed = try write(input, "input-\(UUID().uuidString)", in: desk)
        let server = CLIServer(socket: socket) { await desk.command.reply(to: $0) }
        try await server.start()
        let handle = try FileHandle(forReadingFrom: typed)
        let reply = await withCheckedContinuation { next in
            Thread.detachNewThread {
                next.resume(returning: CLIRelay.answer(["add"] + arguments, isOn: isOn, socket: socket, input: handle) {})
            }
        }
        await server.stop()
        return reply
    }

    @Test func aFileIsCopiedInWithItsNoteAndTags() async throws {
        try await withDesk { desk in
            let file = try write("The harbour closes at nine", "harbour rules.txt", in: desk)
            let reply = try await add(desk, [file.path, "--tag", "#Boats", "--note", "-"], input: "From the office\n")
            #expect(reply.status == 0 && reply.error.isEmpty)
            #expect(reply.output.contains("file") && reply.output.contains("harbour rules  #boats"))
            let item = try #require(try await desk.library.items().first)
            #expect(item.kind == .file && item.tags == ["boats"] && item.text.contains("From the office"))
            #expect(try await desk.library.files(of: item.id).contains { $0.name == "harbour rules.txt" })
            #expect(FileManager.default.fileExists(atPath: file.path))

            await desk.library.startReading()
            var found = ""
            for _ in 0..<100 where !found.contains("harbour rules") {
                try await Task.sleep(for: .milliseconds(50))
                found = await desk.run("search", "closes nine").output
            }
            #expect(found.contains("harbour rules"))
        }
    }

    @Test func pictureFilesBecomePictures() async throws {
        try await withDesk { desk in
            let reply = try await add(desk, [try desk.image().path, "--tag", "red", "--note", "Swatch"])
            #expect(reply.status == 0)
            let item = try #require(try await desk.library.items().first)
            #expect(item.kind == .picture && item.tags == ["red"] && item.text.contains("Swatch"))
        }
    }

    @Test func aFileThatIsAlreadyThereIsNotAddedTwice() async throws {
        try await withDesk { desk in
            let first = try write("same words", "one.txt", in: desk)
            let second = try write("same words", "two.txt", in: desk)
            let picture = try desk.image().path
            #expect(try await add(desk, [first.path, picture]).status == 0)
            let before = try await desk.library.items()
            let reply = try await add(desk, [second.path, picture, "--tag", "late"])
            #expect(reply.status == 0 && reply.error.contains("two.txt is already in your library"))
            #expect(reply.output.split(separator: "\n").count == 2)
            #expect(try await desk.library.items() == before)

            try await desk.library.trash(before.map(\.id))
            #expect(try await add(desk, [first.path]).error.isEmpty)
        }
    }

    @Test func nothingIsAddedWhenOnePathIsWrong() async throws {
        try await withDesk { desk in
            let good = try write("fine", "good.txt", in: desk)
            let empty = try write("", "empty.txt", in: desk)
            let large = desk.directory.appendingPathComponent("large.pdf")
            #expect(FileManager.default.createFile(atPath: large.path, contents: nil))
            try FileHandle(forWritingTo: large).truncate(atOffset: UInt64(FileImport.maxBytes + 1))
            for (path, reason) in [
                (desk.directory.path + "/gone.txt", "no file at"), (desk.directory.path, "Folders"), (empty.path, "empty"), (large.path, "50 MB"),
            ] {
                let reply = try await add(desk, [good.path, path])
                #expect(reply.status == 1 && reply.error.contains(reason), "\(path)")
            }
            #expect(try await add(desk, []).status == 2)
            #expect(try await add(desk, [good.path, "--title", "x"]).status == 2)
            #expect(try await add(desk, [good.path], isOn: false).error.contains("Command Line"))
            #expect(try await desk.library.items().isEmpty)
        }
    }

    @Test func theOriginalComesBackUnchanged() async throws {
        try await withDesk { desk in
            let id = try await FileImport.store(
                try write("page one", "harbour rules.txt", in: desk), named: "harbour/rules\n.txt", in: desk.library
            )
            #expect(await desk.run("show", id.rawValue).output.contains("files: harbour/rules .txt\n"))
            let saved = await withTaskGroup(of: CLIReply.self) { group in
                for _ in 0..<10 { group.addTask { await desk.run("file", id.rawValue) } }
                return await group.reduce(into: []) { $0.append($1) }
            }
            let path = try #require(saved.first).output.trimmingCharacters(in: .newlines)
            #expect(saved.allSatisfy { $0 == CLIReply(output: path + "\n") })
            #expect(path.hasSuffix("/harbour:rules.txt"))
            #expect(try String(contentsOfFile: path, encoding: .utf8) == "page one")
            #expect(!FileManager.default.isWritableFile(atPath: path))
            #expect(try FileManager.default.contentsOfDirectory(atPath: (path as NSString).deletingLastPathComponent).count == 1)
        }
    }

    @Test func aFileIsNamedWhenThereAreSeveral() async throws {
        try await withDesk { desk in
            let id = try await desk.library.add("Trip", kind: .note)
            #expect(await desk.run("file", id.rawValue).error == "This item has no files.\n")
            try await desk.library.addFile(to: id, name: "a.txt", type: "public.plain-text", contents: try write("a", "a.txt", in: desk))
            try await desk.library.addFile(to: id, name: "b.pdf", type: "com.adobe.pdf")
            #expect(await desk.run("file", id.rawValue).error.contains("several files. Name one of:\n  a.txt\n  b.pdf"))
            #expect(await desk.run("file", id.rawValue, "a.txt").output.hasSuffix("/a.txt\n"))
            #expect(await desk.run("file", id.rawValue, "b.pdf").error.contains("not on this Mac yet"))
            #expect(await desk.run("file", id.rawValue, "c").error.contains("No file has that name"))
        }
    }

    @Test func aCoverIsNotTheOriginal() async throws {
        try await withDesk { desk in
            let contents = try write("a", "a.txt", in: desk)
            let id = try await desk.library.add("Book", kind: .file, attaching: [
                Attachment(name: "cover.jpg", type: "public.jpeg", contents: try desk.image()),
                Attachment(name: "book.epub", type: "org.idpf.epub-container", contents: contents),
            ]).item
            #expect(await desk.run("file", id.rawValue).output.hasSuffix("/book.epub\n"))
        }
    }

    @Test func aLinkedFileIsAddedWithItsContents() async throws {
        try await withDesk { desk in
            let file = try write("the real words", "original.txt", in: desk)
            let link = desk.directory.appendingPathComponent("shortcut.txt")
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
            #expect(try await add(desk, [link.path]).status == 0)
            let item = try #require(try await desk.library.items().first)
            let stored = try #require(try await desk.library.files(of: item.id).first { $0.name == "shortcut.txt" })
            let url: URL? = if case .local(let url, _) = stored.contents { url } else { nil }
            #expect(try String(contentsOf: #require(url), encoding: .utf8) == "the real words")
        }
    }

    @Test func aRequestSurvivesTheTripAndOneWithoutFilesIsRefused() async throws {
        try await withDesk { desk in
            let file = try write("words", "a.txt", in: desk)
            let folder = desk.directory.appendingPathComponent("copies")
            let copies = try CLIFile.copies(of: [file.path], in: folder)
            #expect(try copies.map { try String(contentsOf: $0.copy, encoding: .utf8) } == ["words"])
            let request = CLIRequest(arguments: ["add", file.path], files: copies)
            let sent = try JSONDecoder().decode(CLIRequest.self, from: JSONEncoder().encode(request))
            #expect(await desk.command.reply(to: sent).status == 0)
            let older = try JSONDecoder().decode(CLIRequest.self, from: Data("{\"arguments\":[\"add\",\"x\"]}".utf8))
            #expect(await desk.command.reply(to: older).status == 2)
        }
    }
}
#endif
