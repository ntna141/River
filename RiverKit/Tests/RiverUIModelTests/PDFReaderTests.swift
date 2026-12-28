#if os(macOS)
import AppKit
import PDFKit
import RiverLibrary
@testable import RiverUI
import Testing

@MainActor @Suite(.serialized) struct PDFReaderTests {
    private func file(pages: Int, size: CGSize = CGSize(width: 612, height: 792), chapters: [Int] = []) throws -> OpenedFile {
        let plain = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).pdf")
        var box = CGRect(origin: .zero, size: size)
        let context = try #require(CGContext(plain as CFURL, mediaBox: &box, nil))
        for page in 0..<pages {
            context.beginPDFPage(nil)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            ("Page number \(page + 1) \(page % 4 == 1 ? "heron" : "reed")" as NSString)
                .draw(at: NSPoint(x: 72, y: size.height - 100), withAttributes: [.font: NSFont.systemFont(ofSize: 24)])
            NSGraphicsContext.restoreGraphicsState()
            context.endPDFPage()
        }
        context.closePDF()
        guard !chapters.isEmpty else { return OpenedFile(url: plain, isPDF: true, isBook: false) }
        let document = try #require(PDFDocument(url: plain))
        let root = PDFOutline()
        for (index, page) in chapters.enumerated() {
            let chapter = PDFOutline()
            chapter.label = "Chapter \(index + 1)"
            chapter.destination = PDFDestination(page: try #require(document.page(at: page)), at: NSPoint(x: 0, y: size.height))
            root.insertChild(chapter, at: index)
        }
        document.outlineRoot = root
        let marked = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).pdf")
        #expect(document.write(to: marked))
        return OpenedFile(url: marked, isPDF: true, isBook: false)
    }

    private func reader(_ file: OpenedFile, place: ReadingPlace? = nil, match: FileMatch? = nil, width: CGFloat = 1180) throws -> PDFReader {
        let reader = try #require(PDFReader(file: file, place: place, match: match, moved: { _ in }))
        reader.view.setFrameSize(NSSize(width: width, height: 700))
        return reader
    }

    @Test(arguments: [0, 0.35, 0.8]) func thePlaceIsKeptWhenThePaneChangesSize(offset: Double) throws {
        for size in [CGSize(width: 612, height: 792), CGSize(width: 1920, height: 1080), CGSize(width: 300, height: 480)] {
            let place = ReadingPlace(page: 7, offset: offset)
            let reader = try reader(file(pages: 20, size: size), place: place)
            for width in [1180, 590, 456, 900, 1700, 1180] as [CGFloat] {
                reader.view.setFrameSize(NSSize(width: width, height: width == 900 ? 500 : 700))
                let shown = try #require(reader.view.place)
                #expect(shown.page == 7 && abs(shown.offset - offset) < 0.02, "\(size) at \(width): \(shown)")
            }
            reader.close()
        }
    }

    @Test func aPageFitsThePaneWithoutBecomingHuge() throws {
        let reader = try reader(file(pages: 3), width: 2400)
        #expect(reader.view.scaleFactor * 612 <= 901)
        reader.view.setFrameSize(NSSize(width: 456, height: 700))
        #expect(reader.view.scaleFactor * 612 <= 456)
        let slides = try self.reader(file(pages: 3, size: CGSize(width: 1920, height: 1080)), width: 1400)
        #expect(slides.view.scaleFactor * 1920 > 1300)
        slides.close()
        let fitted = reader.view.scaleFactor
        reader.zoom(in: true)
        #expect(reader.view.scaleFactor > fitted)
        reader.resetZoom()
        #expect(abs(reader.view.scaleFactor - fitted) < 0.001)
        reader.close()
    }

    @Test func thePlaceIsSavedAndClamped() throws {
        let file = try file(pages: 5)
        var saved: ReadingPlace?
        let reader = try #require(PDFReader(file: file, place: ReadingPlace(page: 90), match: nil, moved: { saved = $0 }))
        reader.view.setFrameSize(NSSize(width: 800, height: 700))
        #expect(reader.pageCount == 5)
        reader.go(toPage: 2)
        reader.close()
        #expect(saved?.page == 2)
    }

    @Test func aPlaceIsNotLostBeforeThePagesAreShown() throws {
        var saved: ReadingPlace?
        let place = ReadingPlace(page: 3, offset: 0.5)
        let reader = try #require(PDFReader(file: file(pages: 5), place: place, match: nil, moved: { saved = $0 }))
        reader.close()
        #expect(saved == place)
    }

    @Test func findStartsFromTheShownPageAndGoesAround() async throws {
        let reader = try reader(file(pages: 12), place: ReadingPlace(page: 4))
        reader.find("HERON")
        #expect(try await settles { !reader.isSearching })
        #expect(reader.matchCount == 3 && reader.match == 1)
        reader.step(1)
        #expect(reader.match == 2)
        reader.step(1)
        #expect(reader.match == 0)
        reader.step(-1)
        #expect(reader.match == 2)
        reader.find("nothing like this")
        #expect(try await settles { !reader.isSearching })
        #expect(reader.matchCount == 0 && reader.match == nil)
        reader.endFind()
        reader.close()
    }

    @Test func aNewerSearchReplacesAnOlderOne() async throws {
        let reader = try reader(file(pages: 40))
        for query in ["r", "re", "ree", "reed"] {
            reader.find(query)
            try await Task.sleep(for: .milliseconds(query == "re" ? 230 : 20))
        }
        #expect(try await settles { !reader.isSearching })
        #expect(reader.matchCount == 30)
        reader.close()
    }

    @Test func chaptersOpenTheirPage() throws {
        let reader = try reader(file(pages: 12, chapters: [0, 5, 9]))
        #expect(reader.chapters.map(\.title) == ["Chapter 1", "Chapter 2", "Chapter 3"])
        #expect(reader.chapters.map(\.page) == [0, 5, 9])
        reader.go(toPage: 5)
        #expect(reader.view.place?.page == 5)
        reader.close()
    }

    @Test func aSearchResultOpensOnItsPage() throws {
        let reader = try reader(file(pages: 12), place: ReadingPlace(page: 2), match: FileMatch(page: 9, query: "heron"))
        #expect([8, 9].contains(reader.view.place?.page))
        #expect(reader.view.highlightedSelections?.count == 1)
        reader.close()
    }

    @Test func readingPlacesAreRememberedAndLimited() throws {
        let name = "reading-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let places = ReadingPlaces(defaults: defaults)
        for index in 0..<(ReadingPlaces.limit + 3) {
            places.save(ReadingPlace(page: index, offset: 0.25), in: Item.ID(rawValue: "\(index)"), at: Date(timeIntervalSince1970: Double(index)))
        }
        #expect(places.place(in: Item.ID(rawValue: "0")) == nil)
        #expect(places.place(in: Item.ID(rawValue: "2")) == nil)
        #expect(places.place(in: Item.ID(rawValue: "3")) == ReadingPlace(page: 3, offset: 0.25))
        #expect(places.place(in: Item.ID(rawValue: "missing")) == nil)
        defaults.set(["bad": [-4.0, 9, 1], "short": [1.0]], forKey: ReadingPlaces.key)
        #expect(places.place(in: Item.ID(rawValue: "bad")) == nil && places.place(in: Item.ID(rawValue: "short")) == nil)
    }

    private func settles(_ condition: () -> Bool) async throws -> Bool {
        for _ in 0..<200 {
            if condition() { return true }
            try await Task.sleep(for: .milliseconds(25))
        }
        return false
    }
}
#endif
