#if os(macOS)
import AppKit
import PDFKit
import Testing
@testable import RiverEditor

@MainActor @Suite(.serialized, .timeLimit(.minutes(1))) struct EditorPDFTests {
    init() {
        _ = NSApplication.shared
        EditorFiles.folder = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().appendingPathComponent("../../../Shared/Editor").standardizedFileURL
    }

    private func document(_ note: EditorNote, on paper: PaperSize = .letter) async throws -> PDFDocument {
        let data = try await EditorPDF.make(note, on: paper)
        if let folder = ProcessInfo.processInfo.environment["RIVER_PDF_FOLDER"] {
            try data.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(note.title).pdf"))
        }
        return try #require(PDFDocument(data: data))
    }

    private func dot() throws -> Data {
        let context = try #require(CGContext(
            data: nil, width: 3000, height: 2000, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 3000, height: 2000))
        let image = try #require(context.makeImage())
        return try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
    }

    private func drawn(_ page: PDFPage) throws -> NSBitmapImageRep {
        let drawn = try #require(page.thumbnail(of: page.bounds(for: .mediaBox).size, for: .mediaBox).tiffRepresentation)
        return try #require(NSBitmapImageRep(data: drawn))
    }

    private func hasRed(_ page: PDFPage) throws -> Bool {
        let shown = try drawn(page)
        for x in stride(from: 0, to: shown.pixelsWide, by: 8) {
            for y in stride(from: 0, to: shown.pixelsHigh, by: 8) {
                if let color = shown.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB),
                   color.redComponent > 0.8, color.greenComponent < 0.3, color.blueComponent < 0.3 {
                    return true
                }
            }
        }
        return false
    }

    @Test func aLongNoteIsSplitIntoPagesWithEveryLineOnce() async throws {
        let count = 400
        let text = (1...count).map { "Line number \($0) of the harbour log." }.joined(separator: "\n\n")
        let made = try await document(EditorNote(title: "Harbour log", text: text))
        #expect(made.pageCount > 5)
        #expect(made.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String == "Harbour log")
        let words = (0..<made.pageCount).compactMap { made.page(at: $0)?.string }.joined(separator: "\n")
        let numbers = words.matches(of: /number (\d+) of/).compactMap { Int($0.1) }
        #expect(numbers == Array(1...count))
        #expect(words.contains("Harbour log"))
        for index in 0..<made.pageCount {
            #expect(made.page(at: index)?.bounds(for: .mediaBox).size == CGSize(width: 612, height: 792))
        }
    }

    @Test func everyKindOfBlockIsDrawnAndLinksCanBeOpened() async throws {
        let text = """
            Water carries **sand** past [the harbour](https://example.org/harbour).

            ## Speeds

            | Grain | Speed | Notes |
            | --- | ---: | --- |
            | Sand | 0.3 | Moves [first](https://example.org/first) |
            | Gravel | 1.2 | Rolls |

            - Rolling
              - Slowly
            - [x] Measured

            > Quiet water

            ```swift
            let speed = 0.3
            ```

            $$E = mc^2$$

            ![](dot.png)

            The end
            """
        let picture = try dot()
        let made = try await document(EditorNote(
            images: ["dot.png": EditorImage(id: "dot", size: CGSize(width: 3000, height: 2000))], title: "Rivers", text: text,
            loadImage: { _, _ in (picture, "image/png") }
        ), on: .a4)
        #expect(made.pageCount == 2)
        let page = try #require(made.page(at: 0))
        let last = try #require(made.page(at: 1))
        #expect(page.bounds(for: .mediaBox).size == CGSize(width: 595, height: 842))
        let words = try #require(made.string)
        for word in ["Rivers", "sand", "Speeds", "Gravel", "Slowly", "Measured", "Quiet water", "let speed", "The end"] {
            #expect(words.contains(word), "\(word) is missing")
        }
        #expect(!words.contains("**") && !words.contains("```"))
        #expect(try !hasRed(page))
        #expect(try hasRed(last))
        let links = page.annotations.compactMap { annotation in annotation.url.map { ($0.absoluteString, annotation.bounds) } }
        #expect(Set(links.map(\.0)) == ["https://example.org/harbour", "https://example.org/first"])
        let harbour = try #require(links.first { $0.0.hasSuffix("harbour") }?.1)
        #expect(page.selection(for: harbour)?.string?.contains("the harbour") == true)
    }

    @Test func aTableOverSeveralPagesStaysInsideTheMargins() async throws {
        let rows = (1...90).map { "| Grain \($0) | \($0) |" }.joined(separator: "\n")
        let made = try await document(EditorNote(title: "Grains", text: "| Grain | Speed |\n| --- | --- |\n\(rows)"))
        #expect(made.pageCount > 2)
        for index in 0..<made.pageCount {
            let shown = try drawn(try #require(made.page(at: index)))
            let margin = shown.pixelsHigh * 50 / 792
            for y in Array(0..<margin) + Array(shown.pixelsHigh - margin..<shown.pixelsHigh) {
                for x in 0..<shown.pixelsWide {
                    let shade = shown.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB)?.brightnessComponent ?? 1
                    guard shade > 0.97 else {
                        Issue.record("page \(index) has a mark at \(x), \(y)")
                        return
                    }
                }
            }
        }
    }

    @Test func aNoteWithoutATitleHasNoPlaceholder() async throws {
        let made = try await document(EditorNote(text: "Only a line"))
        #expect(made.pageCount == 1)
        #expect(made.string?.contains("Untitled") == false && made.string?.contains("Only a line") == true)
    }
}
#endif
