import Foundation
import Testing
import ZIPFoundation
@testable import RiverLibrary

@Suite(.timeLimit(.minutes(1))) struct LibraryExportTests {
    private func export(_ library: Library, in directory: URL) async throws -> [String: Data] {
        let zip = directory.appending(path: "export.zip")
        try await LibraryExport.write(library, to: zip)
        let archive = try Archive(url: zip, accessMode: .read)
        var found: [String: Data] = [:]
        for entry in archive {
            var contents = Data()
            _ = try archive.extract(entry) { contents += $0 }
            found[entry.path] = contents
        }
        return found
    }

    private func text(_ files: [String: Data], _ path: String) throws -> String {
        String(decoding: try #require(files[path], "\(files.keys.sorted())"), as: UTF8.self)
    }

    @Test func everyKindOfItemIsWritten() async throws {
        try await withLibrary { library, directory in
            let picture = directory.appending(path: "p.png")
            try Data("pixels".utf8).write(to: picture)
            try await library.add("# Trip / plan\n\nSee ![](image-1.png)", tags: ["travel", "say \"hi\""], kind: .note, attaching: [
                Attachment(name: "image-1.png", type: "public.png", contents: picture),
            ])
            try await library.add("Plain words", kind: .note)
            try await library.add("Plain words", kind: .note)
            let gone = try await library.add("Thrown away", kind: .note)
            try await library.trash([gone])
            try await FileImport.store(picture, named: "table.csv", in: library)

            let files = try await export(library, in: directory)
            #expect(Set(files.keys) == [
                "Notes/Trip   plan/Trip   plan.md", "Notes/Trip   plan/image-1.png", "Notes/Plain words.md", "Notes/Plain words 2.md",
                "Files/table/table.md", "Files/table/table.csv",
            ])
            #expect(files["Notes/Trip   plan/image-1.png"] == Data("pixels".utf8))
            let trip = try text(files, "Notes/Trip   plan/Trip   plan.md")
            #expect(trip.contains("tags: [\"say \\\"hi\\\"\", \"travel\"]"))
            #expect(trip.hasSuffix("---\n\n# Trip / plan\n\nSee ![](image-1.png)\n"))
            let table = try text(files, "Files/table/table.md")
            #expect(table.contains("[table.csv](table.csv)"))
        }
    }

    @Test func aFileThatIsNotHereYetIsNamed() async throws {
        try await withLibrary { library, directory in
            let note = try await library.add("Waiting", kind: .note)
            try await library.addFile(to: note, name: "big.zip", type: "public.zip-archive")
            try await library.addFile(to: note, name: "image-1.png", type: "public.png", preview: Data("small".utf8))
            let files = try await export(library, in: directory)
            #expect(files["Notes/Waiting/image-1.png"] == Data("small".utf8))
            #expect(files["Notes/Waiting/big.zip"] == nil)
            let list = try text(files, LibraryExport.missingName)
            #expect(list.contains("Notes/Waiting/big.zip") && list.contains("Notes/Waiting/image-1.png"))
        }
    }

    @Test func anEmptyLibraryStillMakesAnArchive() async throws {
        try await withLibrary { library, directory in
            let files = try await export(library, in: directory)
            #expect(files.isEmpty)
        }
    }
}
