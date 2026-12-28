import AppKit
import RiverLibrary
import RiverMacCapture
import RiverUI
import SwiftUI
import Testing

@MainActor @Suite(.serialized, .timeLimit(.minutes(2))) struct ScreenTests {
    enum Capture: String, CaseIterable {
        case link, linkWithPicture, picture, tallPicture, wordlessPicture, file

        @MainActor func add(to library: Library, in folder: URL) async throws -> Item.ID {
            let source = Item.Source.link(URL(string: "https://example.com/page")!)
            switch self {
            case .link:
                return try await library.add("# A link\n\nwords", source: source, tags: ["one"], kind: .link)
            case .linkWithPicture:
                return try await library.add("A link", source: source, kind: .link, attaching: image(400, 300, "words", in: folder)).item
            case .picture:
                return try await library.add("A shot", kind: .picture, attaching: image(400, 300, "words", in: folder)).item
            case .tallPicture:
                return try await library.add("A page", kind: .picture, attaching: image(200, 2400, "words", in: folder)).item
            case .wordlessPicture:
                return try await library.add(kind: .picture, attaching: image(300, 300, "", in: folder)).item
            case .file:
                let place = folder.appendingPathComponent("\(UUID().uuidString).txt")
                try "words in a file".write(to: place, atomically: true, encoding: .utf8)
                let file = RiverLibrary.Attachment(name: "x.txt", type: "public.plain-text", contents: place, text: "words in a file")
                return try await library.add("A file", kind: .file, attaching: file).item
            }
        }

        @MainActor private func image(_ width: Int, _ height: Int, _ text: String, in folder: URL) throws -> RiverLibrary.Attachment {
            let bitmap = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
            )
            let place = folder.appendingPathComponent("\(UUID().uuidString).png")
            try bitmap?.representation(using: .png, properties: [:])?.write(to: place)
            return RiverLibrary.Attachment(name: "a.png", type: "public.png", contents: place, text: text)
        }
    }

    private func withStage(
        onboarding: CatchStage = .finished, width: CGFloat = 1180, _ body: (MainStage) async throws -> Void
    ) async throws {
        let stage = try MainStage(onboarding: onboarding, width: width)
        defer { stage.close() }
        try await stage.library.createTag("one")
        try await stage.library.createTag("two")
        try await body(stage)
    }

    @Test(arguments: Capture.allCases.filter { $0 != .file }) func aCaptureOpens(_ kind: Capture) async throws {
        try await withStage { stage in
            let id = try await kind.add(to: stage.library, in: stage.directory)
            stage.open(id)
            let sheet = try await stage.sheet()
            for tab in ["Text", "Preview"] where Screen.labels(in: sheet).contains(tab) {
                try await Screen.press(tab, in: sheet)
            }
            try await Screen.press("Options", in: sheet)
            try await Screen.shows("Share…", in: sheet)
            try await Screen.press("Options", in: sheet)
            let tags = try await Screen.popover(from: sheet) { try await Screen.press("Add tag", in: sheet) }
            try await Screen.press("#two", in: tags)
            #expect(try await eventually { try await stage.library.item(id).tags.contains("two") })
            try await Screen.shows("Remove two", in: sheet)
            try await Screen.press("Close", in: sheet)
            #expect(try await stage.sheetCloses())
        }
    }

    @Test func escapeClosesACapture() async throws {
        try await withStage { stage in
            stage.open(try await Capture.link.add(to: stage.library, in: stage.directory))
            let sheet = try await stage.sheet()
            try await Screen.shows("Options", in: sheet)
            Screen.escape(sheet)
            #expect(try await stage.sheetCloses())
        }
    }

    @Test func aCaptureOpensInTheEditorAndBack() async throws {
        try await withStage { stage in
            let id = try await Capture.picture.add(to: stage.library, in: stage.directory)
            stage.open(id)
            try await Screen.press("Open in editor", in: stage.sheet())
            #expect(try await stage.sheetCloses())
            try await Screen.shows("Find in note", in: stage.window)
        }
    }

    @Test func aNoteOpensWithEveryPanel() async throws {
        try await withStage { stage in
            let id = try await stage.library.add("# A note\n\nwords", tags: ["one"])
            stage.open(id)
            let window = stage.window
            try await Screen.shows("Find in note", in: window)
            let tags = try await Screen.popover(from: window) { try await Screen.press("Add tag", in: window) }
            try await Screen.press("#two", in: tags)
            #expect(try await eventually { try await stage.library.item(id).tags.contains("two") })
            Screen.escape(tags)
            let colors = try await Screen.popover(from: window) { try await Screen.press("Highlight and text color", in: window) }
            try await Screen.press("Highlight, yellow", in: colors)
            for button in ["Bold", "Italic", "Heading", "List", "Checklist"] {
                try await Screen.press(button, in: window)
            }
            try await Screen.press("Find in note", in: window)
            try await Screen.shows("Match Case", in: window)
            try await Screen.press("Options", in: window)
            try await Screen.shows("Share…", in: window)
        }
    }

    @Test func aNoteIsDeletedFromItsOptions() async throws {
        try await withStage { stage in
            let id = try await stage.library.add("# A note\n\nwords")
            stage.open(id)
            let window = stage.window
            try await Screen.press("Options", in: window)
            try await Screen.press("Delete note…", in: window)
            try await Screen.shows("Cancel", in: window)
            Screen.escape(window)
            try await Screen.hides("Cancel", in: window)
            try await Screen.shows("Find in note", in: window)
            #expect(try await stage.library.trashed().isEmpty)
            try await Screen.press("Options", in: window)
            try await Screen.press("Delete note…", in: window)
            try await Screen.press("Delete", in: window)
            #expect(try await eventually { try await stage.library.trashed().map(\.id) == [id] })
            try await Screen.hides("Find in note", in: window)
        }
    }

    @Test func aCaptureIsDeletedFromItsOptions() async throws {
        try await withStage { stage in
            let id = try await Capture.link.add(to: stage.library, in: stage.directory)
            stage.open(id)
            let sheet = try await stage.sheet()
            try await Screen.press("Options", in: sheet)
            try await Screen.press("Delete link…", in: sheet)
            try await Screen.press("Delete", in: sheet)
            #expect(try await stage.sheetCloses())
            #expect(try await stage.library.trashed().map(\.id) == [id])
        }
    }

    @Test func aNoteOpensBesideTheLibrary() async throws {
        try await withStage { stage in
            try await stage.library.add("# A note\n\nwords")
            try await Screen.choose("Open to the Side", in: stage.window)
            try await Screen.shows("Find in note", in: stage.window)
            let capture = try await Capture.link.add(to: stage.library, in: stage.directory)
            stage.open(capture)
            _ = try await stage.sheet()
        }
    }

    private func addPDF(_ title: String, pages: Int = 6, to stage: MainStage) async throws -> Item.ID {
        let place = stage.directory.appendingPathComponent("\(UUID().uuidString).pdf")
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let context = try #require(CGContext(place as CFURL, mediaBox: &box, nil))
        for page in 1...pages {
            context.beginPDFPage(nil)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            let words = "\(title), page \(page)\n\n" + String(repeating: "The river runs past the reeds and out to the sea. ", count: 30)
            (words as NSString).draw(in: box.insetBy(dx: 72, dy: 72), withAttributes: [.font: NSFont.systemFont(ofSize: 14)])
            NSGraphicsContext.restoreGraphicsState()
            context.endPDFPage()
        }
        context.closePDF()
        let file = RiverLibrary.Attachment(name: "\(title).pdf", type: "com.adobe.pdf", contents: place)
        return try await stage.library.add("# \(title)", kind: .file, attaching: file).item
    }

    @Test func aDocumentOpensAsAPageLikeANote() async throws {
        try await withStage { stage in
            let window = stage.window
            let id = try await addPDF("Walden", to: stage)
            ReadingPlaces().save(ReadingPlace(page: 2), in: id)
            stage.open(id)
            try await Screen.shows("Page 3 of 6", in: window)
            #expect(window.attachedSheet == nil)
            try await Screen.shows("Open library beside", in: window)
            try await Screen.shows("Open in editor", in: window)
            #expect(!Screen.labels(in: window).contains("Hide notes"))
            try await Screen.press("Find in document", in: window)
            try await Screen.shows("Next match", in: window)
            Screen.escape(window)
            try await Screen.hides("Next match", in: window)
            Screen.escape(window)
            try await Screen.hides("Page 3 of 6", in: window)
            stage.delegate.request.ask(.reopenLast)
            try await Screen.shows("Page 3 of 6", in: window)
            try await Screen.press("Open in editor", in: window)
            try await Screen.shows("Find in note", in: window)
            try await Screen.hides("Page 3 of 6", in: window)
        }
    }

    @Test func aFileOpensAsAPageWithItsText() async throws {
        try await withStage { stage in
            let window = stage.window
            let id = try await Capture.file.add(to: stage.library, in: stage.directory)
            stage.open(id)
            try await Screen.shows("Show text", in: window)
            #expect(window.attachedSheet == nil)
            try await Screen.press("Options", in: window)
            try await Screen.shows("Share…", in: window)
            try await Screen.press("Options", in: window)
            let tags = try await Screen.popover(from: window) { try await Screen.press("Add tag", in: window) }
            try await Screen.press("#two", in: tags)
            #expect(try await eventually { try await stage.library.item(id).tags.contains("two") })
            Screen.escape(tags)
            try await Screen.press("Show text", in: window)
            try await Screen.shows("Create note", in: window)
            try await Screen.press("Show document", in: window)
            try await Screen.hides("Create note", in: window)
            try await Screen.press("Show text", in: window)
            try await Screen.press("Create note", in: window)
            try await Screen.shows("Find in note", in: window)
        }
    }

    @Test func aBookOpensOnItsText() async throws {
        try await withStage { stage in
            let window = stage.window
            let place = stage.directory.appendingPathComponent("book.epub")
            try Data("book".utf8).write(to: place)
            let words = "# Economy\n\n" + String(repeating: "The river runs past the reeds and out to the sea. ", count: 60)
            let file = RiverLibrary.Attachment(name: "book.epub", type: "org.idpf.epub-container", contents: place, text: words)
            stage.open(try await stage.library.add("# Walden", kind: .file, attaching: file).item)
            try await Screen.shows("Create note", in: window)
            #expect(window.attachedSheet == nil)
            try await Screen.press("Open library beside", in: window)
            try await Screen.shows("Drag to move this pane", in: window)
            try await Screen.shows("Show document", in: window)
            stage.reopen()
            try await Screen.shows("Create note", in: window)
        }
    }

    @Test func aDocumentSplitsWithTheLibraryAndAnotherNote() async throws {
        try await withStage { stage in
            let window = stage.window
            let document = try await addPDF("Walden", to: stage)
            stage.open(document)
            try await Screen.press("Open library beside", in: window)
            try await Screen.shows("Drag to move this pane", in: window)
            try await Screen.shows("Page 1 of 6", in: window)
            #expect(UserDefaults.standard.stringArray(forKey: PreferenceKey.besideDocuments) == [document.rawValue])
            stage.open(try await stage.library.add("# A note\n\nwords"))
            try await Screen.shows("Find in note", in: window)
            try await Screen.shows("Hide notes", in: window)
            stage.open(document)
            try await Screen.shows("Page 1 of 6", in: window)
            #expect(window.attachedSheet == nil)
            try await Screen.press("Hide notes", in: window)
            try await Screen.hides("Open in editor", in: window)
            try await Screen.shows("Page 1 of 6", in: window)
            try await Screen.press("Show notes", in: window)
            try await Screen.press("Open in editor", in: window)
            try await Screen.hides("Hide notes", in: window)
            #expect(try await eventually { UserDefaults.standard.stringArray(forKey: PreferenceKey.besideDocuments) == [] })
        }
    }

    @Test func aDocumentInANarrowWindowHidesItsNotes() async throws {
        try await withStage(width: 700) { stage in
            let window = stage.window
            stage.open(try await addPDF("Walden", to: stage))
            try await Screen.press("Hide notes", in: window)
            try await Screen.hides("Open in editor", in: window)
            window.setContentSize(NSSize(width: 1180, height: 760))
            try await Screen.shows("Open in editor", in: window)
            #expect(!Screen.labels(in: window).contains("Show notes"))
        }
    }

    @Test func aDocumentBesideTheLibraryComesBack() async throws {
        try await withStage { stage in
            let window = stage.window
            let document = try await addPDF("Walden", to: stage)
            stage.open(document)
            try await Screen.press("Open library beside", in: window)
            try await Screen.shows("Drag to move this pane", in: window)
            try await Screen.shows("Hide notes", in: window)
            stage.reopen()
            try await Screen.shows("Hide notes", in: window)
            try await Screen.shows("Drag to move this pane", in: window)
        }
    }

    @Test func theLibraryOpensBesideANote() async throws {
        try await withStage { stage in
            stage.open(try await stage.library.add("# A note\n\nwords"))
            try await Screen.press("Open library beside", in: stage.window)
            try await Screen.shows("Drag to move this pane", in: stage.window)
        }
    }

    @Test(arguments: [900, 1180, 1700] as [CGFloat]) func oneButtonSplitsAndClosesTheSplit(width: CGFloat) async throws {
        try await withStage(width: width) { stage in
            let window = stage.window
            stage.open(try await addPDF("Walden", to: stage))
            let place = try await Screen.frame(of: "Open library beside", in: window)
            #expect(!place.isEmpty)
            try await Screen.press("Open library beside", in: window)
            #expect(try await Screen.frame(of: "Close split", in: window) == place)
            #expect(Screen.labels(in: window).filter { $0 == "Close" }.count == 1)
            stage.open(try await stage.library.add("# A note\n\nwords"))
            try await Screen.shows("Find in note", in: window)
            #expect(try await Screen.frame(of: "Close split", in: window) == place)
            #expect(!Screen.labels(in: window).contains("Open library beside"))
            try await Screen.press("Close split", in: window)
            try await Screen.hides("Drag to move this pane", in: window)
            try await Screen.hides("Find in note", in: window)
            try await Screen.shows("Page 1 of 6", in: window)
            #expect(try await Screen.frame(of: "Open library beside", in: window) == place)
            try await Screen.splitKey(window)
            try await Screen.shows("Drag to move this pane", in: window)
            try await Screen.shows("Find in note", in: window)
            try await Screen.splitKey(window)
            try await Screen.hides("Drag to move this pane", in: window)
            try await Screen.shows("Page 1 of 6", in: window)
        }
    }

    @Test func closingTheSplitKeepsTheNoteWithTheLibraryOnTheLeft() async throws {
        let side = UserDefaults.standard.string(forKey: PreferenceKey.librarySide)
        UserDefaults.standard.set("leading", forKey: PreferenceKey.librarySide)
        defer { UserDefaults.standard.set(side, forKey: PreferenceKey.librarySide) }
        try await withStage { stage in
            let window = stage.window
            stage.open(try await stage.library.add("# A note\n\nwords"))
            let place = try await Screen.frame(of: "Open library beside", in: window)
            try await Screen.press("Open library beside", in: window)
            #expect(try await Screen.frame(of: "Close split", in: window) == place)
            stage.open(try await addPDF("Walden", to: stage))
            try await Screen.shows("Page 1 of 6", in: window)
            #expect(try await Screen.frame(of: "Close split", in: window) == place)
            try await Screen.splitKey(window)
            try await Screen.hides("Drag to move this pane", in: window)
            try await Screen.shows("Find in note", in: window)
            try await Screen.hides("Page 1 of 6", in: window)
            try await Screen.press("Open library beside", in: window)
            try await Screen.shows("Page 1 of 6", in: window)
            try await Screen.press("Close split", in: window)
            try await Screen.hides("Drag to move this pane", in: window)
            try await Screen.shows("Find in note", in: window)
        }
    }

    @Test func aNewNoteOpens() async throws {
        try await withStage { stage in
            stage.delegate.request.ask(.newNote)
            try await Screen.shows("Find in note", in: stage.window)
        }
    }

    @Test(arguments: [480, 1180] as [CGFloat]) func theLibraryOpensEveryPanel(width: CGFloat) async throws {
        try await withStage(width: width) { stage in
            let window = stage.window
            try await stage.library.add("# A note\n\nwords", tags: ["one"])
            try await stage.library.add("another")
            #expect(try await eventually { Screen.cards(in: window).count == 2 })

            let picker = try await Screen.popover(from: window) { try await Screen.choose("New Tag…", in: window) }
            #expect(!Screen.labels(in: picker).isEmpty)
            picker.close()

            try await Screen.press("Add", in: window)
            try await Screen.press("New link", in: window)
            try await Screen.shows("Link", in: window)
            try await Screen.press("Add", in: window)
            try await Screen.hides("Link", in: window)

            try await Screen.choose("Select", in: window)
            try await Screen.press("Tag selected items", in: window)
            try await Screen.shows("#", in: window)
            try await Screen.press("Tag selected items", in: window)
            try await Screen.press("Delete selected items", in: window)
            #expect(try await eventually { try await stage.library.items().count == 1 })

            stage.delegate.request.ask(.search("words", LibraryModel.Filter(tag: "one")))
            try await Screen.shows("Similar", in: window)
        }
    }

    @Test func settingsOpenAndCoverRecentlyDeleted() async throws {
        try await withStage { stage in
            let id = try await stage.library.add("# Gone")
            try await stage.library.trash([id])
            stage.delegate.settings.open()
            let sheet = try await stage.sheet()
            try await Screen.press("Open", in: sheet)
            #expect(try await eventually { sheet.attachedSheet != nil })
            let deleted = try #require(sheet.attachedSheet)
            try await Screen.press("Empty", in: deleted)
        }
    }

    @Test func settingsOpenInTheirOwnWindow() async throws {
        try await withStage { stage in
            let window = MainStage.sharedWindow
            window.contentView = NSHostingView(rootView: SettingsView(river: stage.river).services(of: stage.delegate))
            try await Screen.shows("Recently Deleted", in: window)
        }
    }

    @Test func everyStepOfOnboardingOpens() async throws {
        try await withStage(onboarding: .intro) { stage in
            for step in CatchStage.allCases where step.isOpen {
                stage.onboarding.stage = step
                let sheet = try await stage.sheet()
                #expect(try await eventually { !Screen.labels(in: sheet).isEmpty })
                try await Task.sleep(for: .milliseconds(300))
            }
            stage.onboarding.stage = .finished
            #expect(try await stage.sheetCloses())
        }
    }

    @Test func aLibraryThatCannotOpenSaysSo() async throws {
        struct Broken: Error {}
        prepareApp()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("river-\(UUID().uuidString.prefix(8))")
        let delegate = AppDelegate(river: .failure(Broken()), helper: HelperBridge(socketURL: folder.appendingPathComponent("h.sock")))
        let window = MainStage.sharedWindow
        window.contentView = NSHostingView(rootView: MainHost(appDelegate: delegate, catchStage: .constant(.finished)))
        window.orderFrontRegardless()
        try await Screen.shows("River could not open its library", in: window)
        delegate.helper.stop()
        window.contentView = nil
        window.orderOut(nil)
        try? FileManager.default.removeItem(at: folder)
    }
}
