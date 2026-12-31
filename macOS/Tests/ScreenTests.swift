import AppKit
import RiverHelperLink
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
            try await Screen.press("Expand notes", in: stage.sheet())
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
            try await Screen.shows("Expand notes", in: window)
            #expect(!Screen.labels(in: window).contains("Hide notes"))
            try await Screen.press("Find in document", in: window)
            try await Screen.shows("Next match", in: window)
            Screen.escape(window)
            try await Screen.hides("Next match", in: window)
            Screen.escape(window)
            try await Screen.hides("Page 3 of 6", in: window)
            stage.delegate.request.ask(.reopenLast)
            try await Screen.shows("Page 3 of 6", in: window)
            try await Screen.press("Expand notes", in: window)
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
            try await Screen.shows("Turn into note", in: window)
            try await Screen.press("Show document", in: window)
            try await Screen.hides("Turn into note", in: window)
            try await Screen.press("Show text", in: window)
            try await Screen.press("Turn into note", in: window)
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
            try await Screen.shows("Turn into note", in: window)
            #expect(window.attachedSheet == nil)
            try await Screen.press("Open library beside", in: window)
            try await Screen.shows("Drag to move this pane", in: window)
            try await Screen.shows("Show document", in: window)
            stage.reopen()
            try await Screen.shows("Turn into note", in: window)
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
            try await Screen.hides("Expand notes", in: window)
            try await Screen.shows("Page 1 of 6", in: window)
            try await Screen.press("Show notes", in: window)
            try await Screen.press("Expand notes", in: window)
            try await Screen.hides("Hide notes", in: window)
            #expect(try await eventually { UserDefaults.standard.stringArray(forKey: PreferenceKey.besideDocuments) == [] })
        }
    }

    @Test func aDocumentInANarrowWindowHidesItsNotes() async throws {
        try await withStage(width: 700) { stage in
            let window = stage.window
            stage.open(try await addPDF("Walden", to: stage))
            try await Screen.press("Hide notes", in: window)
            try await Screen.hides("Expand notes", in: window)
            window.setContentSize(NSSize(width: 1180, height: 760))
            try await Screen.shows("Expand notes", in: window)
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

    @Test func pressingATagAgainShowsTheWholeLibrary() async throws {
        try await withStage { stage in
            try await stage.library.add("Tagged", tags: ["one"])
            try await stage.library.add("Plain", tags: ["two"])
            @MainActor func shown() -> Int { Screen.cards(in: stage.window).count { !$0.isHiddenOrHasHiddenAncestor } }
            #expect(try await eventually { shown() == 2 })
            for _ in 0..<2 {
                try await Screen.press("#one", in: stage.window)
                try await Screen.shows("Rename", in: stage.window)
                #expect(try await eventually { shown() == 1 })
                try await Screen.press("#one", in: stage.window)
                try await Screen.hides("Rename", in: stage.window)
                #expect(try await eventually { shown() == 2 })
            }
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
            let ways: Set = ["Set up", "Download", "Continue", "Drag over some text", "Done"]
            for step in CatchStage.allCases where step.isOpen {
                stage.onboarding.stage = step
                #expect(try await eventually { !ways.isDisjoint(with: Screen.labels(in: stage.window)) })
                #expect(stage.window.attachedSheet == nil)
                try await Task.sleep(for: .milliseconds(300))
            }
            stage.onboarding.stage = .finished
            #expect(try await eventually { ways.isDisjoint(with: Screen.labels(in: stage.window)) })
        }
    }

    @Test func onboardingKeepsTheLibraryOutOfReach() async throws {
        try await withStage(onboarding: .ready) { stage in
            let window = stage.window
            try await Screen.shows("Done", in: window)
            try await Task.sleep(for: .milliseconds(300))
            #expect(!Screen.labels(in: window).contains("Settings"))
            #expect(!Screen.command("n", keyCode: 45, in: window))
            let field = NSTextView(frame: NSRect(x: 0, y: 0, width: 40, height: 20))
            window.contentView?.addSubview(field)
            window.makeFirstResponder(field)
            #expect(try await eventually { window.firstResponder is KeyboardHold.Holder })
            field.removeFromSuperview()
            Screen.type("\r", keyCode: 36, in: window)
            #expect(try await eventually { stage.onboarding.stage == .finished })
            try await Screen.shows("Settings", in: window)
            #expect(try await eventually { Screen.command("n", keyCode: 45, in: window) })
        }
    }

    @Test func everyOnboardingTrialCanBeTried() async throws {
        try await withStage(onboarding: .sorting) { stage in
            let trial = stage.delegate.trial
            let window = stage.window
            @MainActor func goesOn(to next: CatchStage) async throws {
                let moved = try await eventually {
                    try? await Screen.press("Continue", in: window)
                    return stage.onboarding.stage == next
                }
                #expect(moved)
            }
            #expect(stage.delegate.ignoresInRiver(.region))
            try await Screen.shows("Pages that fit in the window stay pictures.", in: window)
            try await Screen.shows("Pages that run past the window become text.", in: window)
            try await goesOn(to: .search)
            trial.searched("leeks")
            try await goesOn(to: .note)
            trial.wrote()
            try await goesOn(to: .resume)
            trial.resumed()
            try await goesOn(to: .ready)
            try await Screen.shows("Capture selection", in: window)
        }
    }

    @Test func theTourTurnsACaptureIntoANote() async throws {
        try await withStage(onboarding: .tour) { stage in
            let tour = stage.delegate.tour
            let window = stage.window
            var notes: [Item.ID] = []
            for number in 0..<30 {
                let pinned = try await stage.library.add("# Note \(number)\n\nwords")
                try await stage.library.pin(pinned)
                notes.append(pinned)
            }
            try await Screen.shows("Drag over some text", in: window)
            #expect(!stage.delegate.ignoresInRiver(.region))
            #expect(stage.delegate.ignoresInRiver(.capture))
            #expect(!Screen.labels(in: window).contains("Settings"))
            let blank = try await Capture.wordlessPicture.add(to: stage.library, in: stage.directory)
            tour.selecting()
            tour.selected(blank)
            tour.read(blank, hasText: false)
            try await Screen.shows("No text found. Try again.", in: window)
            let id = try await Capture.picture.add(to: stage.library, in: stage.directory)
            tour.selecting()
            tour.read(id, hasText: true)
            tour.selected(id)
            try await Screen.shows("Open your screenshot", in: window)
            #expect(stage.delegate.ignoresInRiver(.region))
            #expect(try await eventually {
                guard let place = tour.place, let size = window.contentView?.bounds.size else { return false }
                return CGRect(origin: .zero, size: size).contains(place)
            })
            try await Screen.press("Open your screenshot", in: window)
            let first = try await stage.sheet()
            try await Screen.shows("Open it full page", in: first)
            #expect(try await eventually { Self.notes(in: first) != nil })
            let field = try #require(Self.notes(in: first))
            first.makeFirstResponder(field)
            field.selectAll(nil)
            field.insertText("", replacementRange: field.selectedRange())
            try await Screen.shows("Write a note", in: first)
            try? await Screen.press("Expand notes", in: first)
            field.insertText("  ", replacementRange: field.selectedRange())
            try await Task.sleep(for: .seconds(1))
            try? await Screen.press("Expand notes", in: first)
            #expect(stage.window.attachedSheet === first && tour.step == .open)
            #expect(!Screen.labels(in: first).contains("Open it full page"))
            field.insertText("From the tour", replacementRange: field.selectedRange())
            try await Screen.shows("Open it full page", in: first)
            try await Screen.press("Close", in: first)
            #expect(try await stage.sheetCloses())
            try await Screen.press("Open your screenshot", in: window)
            let unread = try await stage.sheet(besides: first)
            try? await Screen.press("Text", in: unread)
            #expect(!Screen.labels(in: unread).contains("Turn into note"))
            try await Screen.press("Expand notes", in: unread)
            #expect(try await stage.sheetCloses())
            try await Screen.shows("Edit your note here", in: window)
            #expect(try await stage.library.item(id).text.contains("From the tour"))
            #expect(try await eventually { tour.words != nil })
            try await Screen.press("Back", in: window)
            let again = try await stage.sheet()
            try await Screen.shows("Open it full page", in: again)
            try await Screen.press("Expand notes", in: again)
            #expect(try await stage.sheetCloses())
            try await Screen.press("Next", in: window)
            let sheet = try await stage.sheet(besides: again)
            try await Screen.shows("See the text", in: sheet)
            try await Screen.press("Text", in: sheet)
            try await Screen.shows("Make it a note", in: sheet)
            try await Screen.press("Preview", in: sheet)
            try await Screen.shows("See the text", in: sheet)
            try await Screen.press("Text", in: sheet)
            try await Screen.press("Turn into note", in: sheet)
            #expect(try await stage.sheetCloses())
            try await Screen.shows("Your new note", in: window)
            #expect(try await stage.library.item(id).kind == .picture)
            try await Screen.press("Continue", in: window)
            #expect(stage.onboarding.stage == .sorting)
            let made = stage.delegate.practice.ids
            #expect(made.count == 3 && made.contains(blank) && made.contains(id))
            #expect(PracticeCaptures().ids == made)
            stage.onboarding.stage = .ready
            try await Screen.shows("Your practice captures and notes will be deleted.", in: window)
            #expect(try await stage.library.item(id).id == id)
            try await Screen.press("Done", in: window)
            try await Screen.shows("Settings", in: window)
            #expect(try await eventually { stage.delegate.practice.ids.isEmpty })
            #expect(PracticeCaptures().ids.isEmpty)
            for gone in made {
                await #expect(throws: (any Error).self) { try await stage.library.item(gone) }
            }
            for kept in notes {
                #expect(try await stage.library.item(kept).id == kept)
            }
        }
    }

    private static func notes(in window: NSWindow) -> NSTextView? {
        func find(_ view: NSView) -> NSTextView? {
            if let text = view as? NSTextView, text.accessibilityLabel() == "Notes" { return text }
            return view.subviews.lazy.compactMap(find).first
        }
        return window.contentView.flatMap(find)
    }

    @Test func onlyTheNoteTypedInTheNoteStepIsDeleted() async throws {
        try await withStage(onboarding: .search) { stage in
            let early = try await stage.library.add("Early")
            stage.delegate.wrote(early)
            stage.onboarding.stage = .note
            try await Screen.shows("Write something", in: stage.window)
            let typed = try await stage.library.add("Typed")
            stage.delegate.wrote(typed)
            let later = try await stage.library.add("Later")
            stage.delegate.wrote(later)
            #expect(stage.delegate.practice.ids == [typed])
            stage.onboarding.stage = .ready
            try await Screen.shows("Your practice captures and notes will be deleted.", in: stage.window)
            try await Screen.press("Done", in: stage.window)
            #expect(try await eventually { stage.delegate.practice.ids.isEmpty })
            await #expect(throws: (any Error).self) { try await stage.library.item(typed) }
            #expect(try await stage.library.item(early).id == early)
            #expect(try await stage.library.item(later).id == later)
        }
    }

    @Test func theTourStartsAgainFromBack() async throws {
        try await withStage(onboarding: .tour) { stage in
            let tour = stage.delegate.tour
            let id = try await Capture.picture.add(to: stage.library, in: stage.directory)
            try await Screen.shows("Drag over some text", in: stage.window)
            tour.selected(id)
            tour.read(id, hasText: true)
            try await Screen.shows("Open your screenshot", in: stage.window)
            try await Screen.press("Back", in: stage.window)
            try await Screen.shows("Drag over some text", in: stage.window)
            #expect(tour.item == nil)
            #expect(!Screen.labels(in: stage.window).contains("Continue"))
            stage.onboarding.stage = .sorting
            try await Screen.shows("Pages that run past the window become text.", in: stage.window)
            try await Screen.hides("Drag over some text", in: stage.window)
            try await Screen.press("Back", in: stage.window)
            try await Screen.shows("Drag over some text", in: stage.window)
            #expect(stage.onboarding.stage == .tour)
            try await Screen.press("Continue", in: stage.window)
            #expect(stage.onboarding.stage == .sorting)
        }
    }

    @Test func aTourTipStaysInViewAndClearOfItsTarget() {
        let space = CGSize(width: 900, height: 600)
        let tip = CGSize(width: 320, height: 140)
        for target in [
            CGRect(x: 20, y: 80, width: 200, height: 160), CGRect(x: 680, y: 420, width: 200, height: 160),
            CGRect(x: 40, y: 20, width: 820, height: 300), CGRect(x: 400, y: 250, width: 96, height: 28),
        ] {
            let origin = TipPlacement.origin(of: tip, in: space, target: target, edges: [.trailing, .leading, .bottom, .top], rest: .center)
            let placed = CGRect(origin: origin, size: tip)
            #expect(CGRect(origin: .zero, size: space).contains(placed))
            #expect(!placed.intersects(target))
        }
    }

    @Test(arguments: [CatchStage.page, .search, .note, .resume]) func aTrialCannotBeSkipped(_ step: CatchStage) async throws {
        try await withStage(onboarding: step) { stage in
            try await Screen.shows("Continue", in: stage.window)
            #expect(!Screen.labels(in: stage.window).contains("Skip"))
            try? await Screen.press("Continue", in: stage.window)
            Screen.type("\r", keyCode: 36, in: stage.window)
            try await Task.sleep(for: .milliseconds(200))
            #expect(stage.onboarding.stage == step)
        }
    }

    @Test(arguments: [(CatchStage.page, ShortcutAction.capture), (.tour, .region), (.search, .search), (.note, .note), (.resume, .notch)])
    func aTrialLetsItsShortcutChange(_ step: CatchStage, _ action: ShortcutAction) async throws {
        try await withStage(onboarding: step) { stage in
            let shortcuts = stage.delegate.shortcuts
            try await Screen.press("Change shortcut", in: stage.window)
            #expect(shortcuts.recording == action)
            try await Screen.shows("Press shortcut…", in: stage.window)
            stage.onboarding.stage = .sorting
            #expect(try await eventually { shortcuts.recording == nil })
        }
    }

    @Test func theOnboardingCardStaysPutOnTheTour() async throws {
        try await withStage(onboarding: .page) { stage in
            stage.delegate.trial.passed = [.page]
            let before = try await Screen.frame(of: "Back", in: stage.window)
            stage.onboarding.stage = .tour
            try await Screen.shows("Drag over some text", in: stage.window)
            let after = try await Screen.frame(of: "Back", in: stage.window)
            #expect(abs(before.minX - after.minX) < 2 && abs(before.minY - after.minY) < 2)
        }
    }

    @Test func onboardingGoesBackToEveryStep() async throws {
        try await withStage(onboarding: .ready) { stage in
            let steps = CatchStage.allCases.filter { $0.isOpen && ($0 != .chrome || stage.delegate.chrome.hasBrowser) }
            for step in steps.dropLast().reversed() {
                try await Screen.press("Back", in: stage.window)
                #expect(stage.onboarding.stage == step)
                try await Task.sleep(for: .milliseconds(350))
            }
            try await Screen.hides("Back", in: stage.window)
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
