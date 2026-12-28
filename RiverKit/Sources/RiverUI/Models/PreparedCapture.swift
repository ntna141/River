import CoreGraphics
import Foundation
import RiverLibrary

public struct PreparedCapture: Sendable {
    static let previewLines = 8
    public static let column: CGFloat = 620
    public static let displaySide = 2800
    public static let longestSide = 8192

    public let entry: LibraryEntry
    public let file: FileID?
    public let image: CGImage?
    public let captured: [NoteBlock]
    public let files: [String: FileInfo]
    public let capturedText: String
    let capturedMarkdown: String
    public let initial: (text: String, version: Data)?
    public let isGone: Bool
    public let opened: OpenedFile?

    public static func prepare(
        entry: LibraryEntry, scale: CGFloat, library: any NoteStore
    ) async -> PreparedCapture {
        async let image = loadImage(entry.picture, scale: scale, library: library)
        async let parsed = parse(entry, library: library)
        async let loadedState = state(of: entry.id, library: library)
        async let original = OpenedFile.original(of: entry, library: library)
        let (text, state) = await (parsed, loadedState)
        return await PreparedCapture(
            entry: entry, file: text.file, image: image, captured: text.captured, files: text.files,
            capturedText: text.plain, capturedMarkdown: text.markdown, initial: state.found, isGone: state.isGone, opened: original
        )
    }

    public var canToggle: Bool {
        (image != nil || opened != nil) && !captured.isEmpty
    }

    public var linkPreview: AttributedString? {
        guard entry.kind == .link, image == nil else { return nil }
        let paragraphs = captured.lazy.compactMap { block -> String? in
            if case .image = block.kind { return nil }
            return block.text.isEmpty ? nil : block.text
        }
        let text = paragraphs.prefix(Self.previewLines + 1).joined(separator: "\n\n")
        return text.isEmpty ? nil : NoteBlockView.inline(text)
    }

    private static func state(
        of id: Item.ID, library: any NoteStore
    ) async -> (found: (text: String, version: Data)?, isGone: Bool) {
        do {
            let found = try await library.state(of: id)
            return (found, found == nil)
        } catch {
            return (nil, false)
        }
    }

    private static func loadImage(_ picture: LibraryEntry.Picture?, scale: CGFloat, library: any NoteStore) async -> CGImage? {
        guard let picture else { return nil }
        let side = pixels(showing: picture.aspect, scale: scale)
        return try? await library.thumbnail(of: picture.file, maxSide: side)
    }

    public static func capturedText(for entry: LibraryEntry, library: any NoteStore) async -> String {
        await parse(entry, library: library).plain
    }

    @concurrent
    private static func parse(
        _ entry: LibraryEntry, library: any NoteStore
    ) async -> (file: FileID?, captured: [NoteBlock], files: [String: FileInfo], plain: String, markdown: String) {
        let attached = (try? await library.files(of: entry.id)) ?? []
        let files = Dictionary(attached.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        let text = try? await library.capturedText(of: entry.id, preferred: entry.picture?.file)
        let shown = attached.first { $0.id == entry.picture?.file }.map { NotePicture.address(of: $0.name) }
        let captured = NoteBlock.blocks(of: entry.kind == .file ? text?.text ?? "" : Titled(text?.text ?? "").body).filter { block in
            guard case .image(let file) = block.kind else { return true }
            return file != shown
        }
        let plain = captured.map(\.text).filter { !$0.isEmpty }.joined(separator: "\n\n")
        return (text?.file, captured, files, plain, text?.text ?? "")
    }

    public static func isLong(_ aspect: Double) -> Bool {
        aspect < 0.4
    }

    public static func pixels(showing aspect: Double?, scale: CGFloat) -> Int {
        guard let aspect, isLong(aspect) else { return displaySide }
        return min(max(Int((column * scale / aspect).rounded(.up)), displaySide), longestSide)
    }
}
