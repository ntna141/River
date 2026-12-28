import CoreGraphics
import Foundation
import RiverEditor
import Testing
import UniformTypeIdentifiers
@testable import RiverLibrary
@testable import RiverUI

@Suite(.timeLimit(.minutes(1))) @MainActor struct NoteExportTests {
    private static let png = Data(
        base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=="
    )!

    private func export(_ title: String, _ body: String, in library: Library) -> NoteExport {
        NoteExport(title: title, body: body, item: nil, cover: nil, store: library)
    }

    @Test func aNoteWithoutPicturesIsOneMarkdownFile() async throws {
        try await withLibrary { library, _ in
            let session = NoteSession(OpenNote(store: library))
            #expect(session.note.draft.text.isEmpty)
            session.note.draft.title = "Harbour: plans / budget"
            session.note.draft.body = "buy **milk**"
            let export = try #require(session.shareContent.export)
            let files = try await export.markdown()
            defer { files.discard() }
            let file = try #require(files.single)
            #expect(file.lastPathComponent == "Harbour  plans   budget.md")
            #expect(try String(contentsOf: file, encoding: .utf8) == "# Harbour: plans / budget\n\nbuy **milk**")
        }
    }

    @Test func picturesInANoteAreExportedNextToIt() async throws {
        try await withLibrary { library, directory in
            let note = OpenNote(store: library)
            note.draft.title = "Rivers"
            let shown = try #require(await note.addPicture(Self.png))
            let unused = try #require(await note.addPicture(Self.png))
            note.draft.body = "Look\n\n\(NotePicture.line(of: shown))"
            await note.draft.flush()
            let files = try await note.export.markdown()
            #expect(files.single == nil && files.urls.map(\.lastPathComponent) == ["Rivers.md", shown] && shown != unused)
            #expect(try !Data(contentsOf: files.urls[1]).isEmpty)

            let destination = directory.appendingPathComponent("Saved")
            try files.save(to: destination)
            #expect(try Set(FileManager.default.contentsOfDirectory(atPath: destination.path)) == ["Rivers.md", shown])
            files.discard()
            #expect(!FileManager.default.fileExists(atPath: files.urls[0].path))
        }
    }

    @Test func aCaptureExportsItsPageWithItsPicture() async throws {
        try await withLibrary { library, directory in
            let contents = directory.appendingPathComponent("screen.png")
            try Self.png.write(to: contents)
            let added = try await library.add(
                "# Rivers", kind: .picture,
                attaching: Attachment(name: "screen.png", type: UTType.png.identifier, contents: contents, text: "# Page\n\nWater carries **sand**.")
            )
            let entry = LibraryEntry(
                item: try await library.item(added.item), snippet: "", picture: await LibraryModel.pictures(of: [added.item], in: library)[added.item]
            )
            let capture = await PreparedCapture.prepare(entry: entry, scale: 2, library: library)
            let session = CaptureSession(library: library, prepared: capture, createNote: { _ in })
            let export = try #require(session.shareContent.export)
            let files = try await export.markdown()
            defer { files.discard() }
            #expect(files.urls.map(\.lastPathComponent) == ["Rivers.md", "screen.png"])
            #expect(try String(contentsOf: files.urls[0], encoding: .utf8) == "# Rivers\n\n![](screen.png)\n\nWater carries **sand**.")
            #expect(try Data(contentsOf: files.urls[1]) == Self.png)
        }
    }

    @Test func namesAreSafeForFiles() async throws {
        try await withLibrary { library, _ in
            #expect(export("", "text", in: library).name == "Note")
            #expect(export("..", "text", in: library).name == "Note")
            #expect(export("../../etc", "text", in: library).name == "etc")
            #expect(export(String(repeating: "a", count: 300), "text", in: library).name.count == 80)
        }
    }
}
