import Foundation
import Testing
@testable import RiverLibrary

@Suite(.timeLimit(.minutes(1))) struct EmbeddedTextTests {
    private func cleaned(_ passages: String..., model: String = "fake") -> EmbeddedText {
        EmbeddedText(model: model, passages: passages.map { EmbeddedText.Passage(text: $0, vector: meaning($0)) })
    }

    @Test func theTextIsThePassagesOnePerLine() {
        #expect(cleaned("receipt from the airport", "ideas for the garden").text == "receipt from the airport\nideas for the garden")
    }

    @Test func aHeaderSitsAboveThePassagesWithABlankLineAndKeepsItsVector() {
        let headed = cleaned("receipt from the airport", "ideas for the garden").headed(by: "# Spring", vector: meaning("spring"))
        #expect(headed.text == "# Spring\n\nreceipt from the airport\nideas for the garden")
        #expect(Chunk.cover(headed.chunks, headed.text))
        #expect(EmbeddedText(model: "fake", passages: []).headed(by: "# Spring", vector: meaning("spring")).text == "# Spring")
    }

    @Test func textSavedWithoutVectorsIsEmbeddedByRiver() async throws {
        try await withLibrary { library, directory in
            let embedded = Embedded()
            await library.startEmbedding(with: fakeEmbedder(recording: embedded), quiet: .seconds(3600))
            let picture = Attachment(name: "Window.png", type: "public.png", contents: try source(in: directory, "pixels"))
            let added = try await library.add(.unembedded("ideas for the garden"), kind: .note, attaching: picture)
            #expect(try await library.item(added.item).text == "ideas for the garden")
            await library.flushEmbedding()
            #expect(await embedded.all == ["ideas for the garden"])
        }
    }

    private func caught(
        _ text: EmbeddedText, asNote: Bool, by library: Library, in directory: URL
    ) async throws -> (item: Item.ID, file: FileID) {
        let picture = Attachment(name: "Window.png", type: "public.png", contents: try source(in: directory, "pixels"))
        return try await library.add(text, kind: asNote ? .note : .picture, attaching: picture)
    }

    @Test func anArticleIsSavedAsTheNote() async throws {
        try await withLibrary { library, directory in
            let added = try await caught(cleaned("receipt from the airport", "ideas for the garden"), asNote: true, by: library, in: directory)
            #expect(try await library.item(added.item).text == "receipt from the airport\nideas for the garden")
            #expect(try await library.text(of: added.file).isEmpty)
            #expect(try await library.item(added.item).kind == .note)
        }
    }

    @Test func anyOtherPageIsSavedWithItsPictureAndTheNoteLeftEmpty() async throws {
        try await withLibrary { library, directory in
            let added = try await caught(cleaned("receipt from the airport", "ideas for the garden"), asNote: false, by: library, in: directory)
            #expect(try await library.item(added.item).text.isEmpty)
            #expect(try await library.text(of: added.file) == [0: "receipt from the airport\nideas for the garden"])
            #expect(try await library.item(added.item).kind == .picture)
            #expect(try await library.search("airport").map(\.id) == [added.item])
        }
    }

    @Test func aLinkIndexesBothCapturedTextAndNotes() async throws {
        try await withLibrary { library, directory in
            await library.startEmbedding(with: fakeEmbedder(), quiet: .seconds(3600))
            let preview = Attachment(name: "preview.png", type: "public.png", contents: try source(in: directory, "pixels"))
            let added = try await library.add(
                .unembedded("ideas for the garden"), kind: .link, title: "Spring", notes: "airport",
                source: .link(URL(string: "https://example.org")!), attaching: preview
            )
            await library.flushEmbedding()
            #expect(try await library.searchMeaning("flower soil", kinds: [.link]).map(\.id) == [added.item])
            #expect(try await library.searchMeaning("flight", kinds: [.link]).map(\.id) == [added.item])
            #expect(try await library.searchMeaning("flower soil", kinds: [.picture]).isEmpty)
        }
    }

    @Test func aScreenshotKeepsItsTitleAsItsNote() async throws {
        try await withLibrary { library, directory in
            let picture = Attachment(name: "Window.png", type: "public.png", contents: try source(in: directory, "pixels"))
            let added = try await library.add(cleaned("ideas for the garden"), kind: .picture, title: "Spring", attaching: picture)
            #expect(try await library.item(added.item).text == "# Spring")
            #expect(try await library.text(of: added.file) == [0: "ideas for the garden"])
            #expect(try await library.search("spring").map(\.id) == [added.item])
        }
    }

    @Test func aScreenshotIsFoundByItsWordsAndNeverEmbedded() async throws {
        try await withLibrary { library, directory in
            let embedded = Embedded()
            await library.startEmbedding(with: fakeEmbedder(recording: embedded), quiet: .seconds(3600))
            let picture = Attachment(name: "Window.png", type: "public.png", contents: try source(in: directory, "pixels"))
            let added = try await library.add(cleaned("ideas for the garden"), kind: .picture, title: "Spring", attaching: picture)
            try await library.setText("# Spring flowers", of: added.item)
            await library.flushEmbedding()

            #expect(try await library.waiting() == 0)
            #expect(await embedded.all.isEmpty)
            #expect(try await library.chunks(of: added.item, model: "fake").isEmpty)
            #expect(try await library.search("garden").map(\.id) == [added.item])
            #expect(try await library.searchMeaning("flower soil").isEmpty)
        }
    }

    @Test func aScreenshotBecomesANoteWithItsTextAndPicturesAndIsEmbeddedThen() async throws {
        try await withLibrary { library, directory in
            let embedded = Embedded()
            await library.startEmbedding(with: fakeEmbedder(recording: embedded), quiet: .seconds(3600))
            let text = cleaned("# Spring\n\n![](Window.png)\n", "ideas for the garden")
            let picture = Attachment(name: "Window.png", type: "public.png", contents: try source(in: directory, "pixels"))
            let screenshot = try await library.add(text, kind: .picture, title: "Spring", attaching: picture)
            try await library.addFile(to: screenshot.item, name: "image-1.png", type: "public.png", contents: try source(in: directory, "figure"))
            await library.flushEmbedding()
            #expect(await embedded.all.isEmpty)

            let note = try await library.note(from: screenshot.file)
            await library.flushEmbedding()

            let item = try await library.item(note)
            #expect(item.text == "# Spring\n\n![](Window.png)\n\nideas for the garden")
            #expect(item.kind == .note)
            #expect(try await library.files(of: note).map(\.name) == ["Window.png", "image-1.png"])
            #expect(await embedded.all == ["# Spring\n\n\n\nideas for the garden"])
            #expect(try await library.search("flower soil").map(\.id) == [note])
        }
    }

    @Test func aScreenshotSavedAsPlainTextBecomesANoteUnderItsTitleAndPicture() async throws {
        try await withLibrary { library, directory in
            let picture = Attachment(
                name: "Window.png", type: "public.png", contents: try source(in: directory, "pixels"), text: "ideas for the garden"
            )
            let screenshot = try await library.add("# Spring", kind: .picture, attaching: picture)
            let note = try await library.note(from: screenshot.file)
            #expect(try await library.item(note).text == "# Spring\n\n![](Window.png)\n\nideas for the garden")
        }
    }

    @Test func aCleanedArticleIsFoundByMeaningAtOnceAndNeverEmbeddedAgain() async throws {
        try await withLibrary { library, directory in
            let embedded = Embedded()
            await library.startEmbedding(with: fakeEmbedder(recording: embedded), quiet: .seconds(3600))
            let id = try await caught(cleaned("receipt from the airport", "ideas for the garden"), asNote: true, by: library, in: directory).item

            let hits = try await library.search("flower soil")
            #expect(hits.map(\.id) == [id])
            #expect(hits.first?.snippet == "ideas for the garden")
            await library.flushEmbedding()
            #expect(try await library.waiting() == 0)
            #expect(await embedded.all.isEmpty)
            #expect(try await library.vectors(for: id, model: "fake") == [meaning("receipt from the airport"), meaning("ideas for the garden")].map(unit))
        }
    }

    @Test(arguments: [true, false])
    func aByteOrderMarkInAPassageDoesNotGetItEmbeddedAgain(asNote: Bool) async throws {
        try await withLibrary { library, directory in
            let embedded = Embedded()
            await library.startEmbedding(with: fakeEmbedder(recording: embedded), quiet: .seconds(3600))
            let added = try await caught(
                cleaned("receipt from\u{FEFF} the airport", "ideas for the garden"), asNote: asNote, by: library, in: directory
            )

            await library.flushEmbedding()
            let saved = asNote ? try await library.item(added.item).text : try await library.text(of: added.file)[0]
            #expect(saved == "receipt from the airport\nideas for the garden")
            #expect(await embedded.all.isEmpty)
        }
    }

    @Test func aPassageThatCameWithoutAVectorIsEmbeddedByRiver() async throws {
        try await withLibrary { library, directory in
            let embedded = Embedded()
            await library.startEmbedding(with: fakeEmbedder(recording: embedded), quiet: .seconds(3600))
            let text = EmbeddedText(model: "fake", passages: [
                EmbeddedText.Passage(text: "receipt from the airport", vector: meaning("receipt from the airport")),
                EmbeddedText.Passage(text: "ideas for the garden", vector: []),
            ])
            let id = try await caught(text, asNote: true, by: library, in: directory).item

            await library.flushEmbedding()
            #expect(await embedded.all == ["receipt from the airport\nideas for the garden"])
            #expect(try await library.search("flower soil").map(\.id) == [id])
        }
    }

    @Test func editingAnArticlesNoteEmbedsItAfresh() async throws {
        try await withLibrary { library, directory in
            let embedded = Embedded()
            await library.startEmbedding(with: fakeEmbedder(recording: embedded), quiet: .seconds(3600))
            let id = try await caught(cleaned("receipt from the airport"), asNote: true, by: library, in: directory).item
            try await library.setText("receipt from the airport and a recipe", of: id)

            await library.flushEmbedding()
            #expect(await embedded.all == ["receipt from the airport and a recipe"])
        }
    }

    @Test func vectorsFromAnotherModelAreReplaced() async throws {
        try await withLibrary { library, directory in
            let embedded = Embedded()
            await library.startEmbedding(with: fakeEmbedder(recording: embedded), quiet: .seconds(3600))
            let id = try await caught(cleaned("receipt from the airport", model: "older"), asNote: true, by: library, in: directory).item

            await library.flushEmbedding()
            #expect(await embedded.all == ["receipt from the airport"])
            #expect(try await library.vectors(for: id, model: "older").isEmpty)
        }
    }

    @Test func textThatCameWithAPictureIsSavedWithItAndEmbeddedByRiver() async throws {
        try await withLibrary { library, directory in
            let embedded = Embedded()
            await library.startEmbedding(with: fakeEmbedder(recording: embedded), quiet: .seconds(3600))
            let picture = Attachment(
                name: "Window.png", type: "public.png", contents: try source(in: directory, "pixels"), text: "receipt from the airport"
            )
            let added = try await library.add(attaching: picture)

            #expect(try await library.item(added.item).text.isEmpty)
            #expect(try await library.text(of: added.file) == [0: "receipt from the airport"])
            #expect(try await library.search("airport").map(\.id) == [added.item])
            await library.flushEmbedding()
            #expect(await embedded.all == ["receipt from the airport"])
        }
    }

    @Test func aCatchThatCannotBeSavedLeavesNothingBehind() async throws {
        try await withLibrary { library, directory in
            let missing = Attachment(name: "Window.png", type: "public.png", contents: directory.appendingPathComponent("nowhere"))
            await #expect(throws: CocoaError.self) {
                _ = try await library.add(cleaned("receipt from the airport"), kind: .picture, attaching: missing)
            }
            let saved = try await library.items()
            #expect(saved.isEmpty)
            #expect(try rows(directory, in: "file_text") == 0)
            #expect(try rows(directory, in: "vectors") == 0)
        }
    }

    @Test func chunksCoverATextOnlyWhenTheyReachItsEndWithoutAGap() {
        let chunks = cleaned("one", "two").chunks
        #expect(Chunk.cover(chunks, "one\ntwo"))
        #expect(!Chunk.cover(chunks, "one\ntwo and more"))
        #expect(!Chunk.cover(Array(chunks.dropFirst()), "one\ntwo"))
        #expect(!Chunk.cover(chunks, "ONE\ntwo"))
        #expect(!Chunk.cover([], ""))
    }

    private func unit(_ vector: [Float]) -> [Float] {
        Vectors.unpack(Vectors.pack(vector)!)
    }
}
