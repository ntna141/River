import Foundation
import Testing
@testable import RiverLibrary

@Suite struct FileTextTests {
    func item(_ library: Library, note: String = "", tags: Set<String> = [], pages: String...) async throws -> (Item.ID, FileID) {
        let item = try await library.add(note, tags: tags)
        let file = try await library.addFile(to: item, name: "caught.png", type: "public.png")
        for (page, text) in pages.enumerated() {
            try await library.setText(text, of: file, page: page)
        }
        return (item, file)
    }

    @Test func textReadFromAFileIsKeptPerPage() async throws {
        try await withLibrary { library, directory in
            let (_, image) = try await item(library, pages: "WiFi password: hunter2")
            let (_, pdf) = try await item(library)
            try await library.setText("Signed on the last day", of: pdf, page: 2)
            try await library.setText("This agreement is made", of: pdf, page: 0)

            #expect(try await library.text(of: image) == [0: "WiFi password: hunter2"])
            #expect(try await Library(directory: directory).text(of: pdf) == [0: "This agreement is made", 2: "Signed on the last day"])
            #expect(try await library.text(of: FileID()).isEmpty)
        }
    }

    @Test func anItemIsFoundByWordsInItsFile() async throws {
        try await withLibrary { library, _ in
            let (caught, _) = try await item(library, note: "from the cafe", pages: "WiFi password: hunter2", "Open until late at the Régence")
            try await library.add("ideas for the garden")

            let hits = try await library.search("hunter")
            #expect(hits.map(\.id) == [caught])
            #expect(hits.first?.snippet.contains("hunter2") == true)
            #expect(try await library.search("regen").map(\.id) == [caught])
            #expect(try await library.search("nothing").isEmpty)
        }
    }

    @Test func aMatchInTheNoteAndTheFileBeatsManyMatchingPages() async throws {
        try await withLibrary { library, _ in
            let (pdf, _) = try await item(library, pages: "the lease begins", "the lease continues", "the lease ends")
            let (both, _) = try await item(library, note: "lease meeting", pages: "notes about a lease, written by hand")

            let hits = try await library.search("lease")
            #expect(hits.map(\.id) == [both, pdf])
            #expect(hits.first?.snippet == "lease meeting")
        }
    }

    @Test func readingAPageAgainReplacesItsOldWords() async throws {
        try await withLibrary { library, _ in
            let (caught, file) = try await item(library, pages: "receipt from the airport")
            try await library.setText("ticket for the train", of: file)

            #expect(try await library.text(of: file) == [0: "ticket for the train"])
            #expect(try await library.search("airport").isEmpty)
            #expect(try await library.search("train").map(\.id) == [caught])
        }
    }

    @Test func aRemovedFilesWordsNeverTurnUpAgain() async throws {
        try await withLibrary { library, directory in
            let (kept, file) = try await item(library, pages: "receipt from the airport")
            try await library.removeFile(file)
            #expect(try await library.search("airport").isEmpty)
            #expect(try await library.items().map(\.id) == [kept])

            for _ in 0..<3 {
                let (gone, _) = try await item(library, pages: "receipt from the airport")
                try await library.delete(gone)
                _ = try await item(library, pages: "ideas for the garden")
            }
            #expect(try await library.search("airport receipt").isEmpty)
            #expect(try await library.search("garden").count == 3)
            #expect(try rows(directory, in: "file_text") == 3)
        }
    }

    @Test func fileWordsRespectTheTag() async throws {
        try await withLibrary { library, _ in
            let (work, _) = try await item(library, tags: ["work"], pages: "quarterly invoice")
            _ = try await item(library, tags: ["home"], pages: "plumber invoice")
            #expect(try await library.search("invoice").count == 2)
            #expect(try await library.search("invoice", tagged: "Work").map(\.id) == [work])
        }
    }

    @Test func textForAFileThatIsGoneIsRefused() async throws {
        try await withLibrary { library, directory in
            let (_, file) = try await item(library)
            try await library.removeFile(file)
            await #expect(throws: LibraryError.unknownFile(file)) {
                try await library.setText("too late", of: file)
            }
            #expect(try rows(directory, in: "file_text") == 0)
        }
    }
}
