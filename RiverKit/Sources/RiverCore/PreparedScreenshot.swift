import CoreGraphics
import Foundation
import RiverKit

public struct PreparedScreenshot: Sendable {
    public static let column: CGFloat = 620
    public static let displaySide = 2800
    public static let longestSide = 8192

    public let entry: LibraryEntry
    public let picture: LibraryEntry.Picture
    public let image: CGImage?
    public let captured: [NoteBlock]
    public let files: [String: FileInfo]
    public let capturedText: String
    public let initial: (text: String, version: Data)?
    public let isGone: Bool

    public init(
        entry: LibraryEntry,
        picture: LibraryEntry.Picture,
        image: CGImage?,
        captured: [NoteBlock],
        files: [String: FileInfo],
        capturedText: String,
        initial: (text: String, version: Data)?,
        isGone: Bool
    ) {
        self.entry = entry
        self.picture = picture
        self.image = image
        self.captured = captured
        self.files = files
        self.capturedText = capturedText
        self.initial = initial
        self.isGone = isGone
    }

    @MainActor
    public static func prepare(
        entry: LibraryEntry, picture: LibraryEntry.Picture, scale: CGFloat, library: Library
    ) async -> PreparedScreenshot {
        let side = pixels(showing: picture.aspect, scale: scale)
        let entryID = entry.id
        let hasNotes = entry.kind == .screen
        async let loadedImage = try? await library.thumbnail(of: picture.file, maxSide: side)
        async let parsed = parse(entryID: entryID, picture: picture, library: library)
        async let loadedState = hasNotes ? (try? await library.state(of: entryID)) : nil
        let (image, text, state) = await (loadedImage, parsed, loadedState)
        return PreparedScreenshot(
            entry: entry, picture: picture, image: image, captured: text.captured, files: text.files,
            capturedText: text.plain, initial: state, isGone: hasNotes && state == nil
        )
    }

    @concurrent
    public static func capturedText(
        for entryID: Item.ID, picture: LibraryEntry.Picture, library: Library
    ) async -> String {
        await parse(entryID: entryID, picture: picture, library: library).plain
    }

    @concurrent
    private static func parse(
        entryID: Item.ID, picture: LibraryEntry.Picture, library: Library
    ) async -> (captured: [NoteBlock], files: [String: FileInfo], plain: String) {
        let attached = (try? await library.files(of: entryID)) ?? []
        let files = Dictionary(attached.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        let text = ((try? await library.text(of: picture.file)) ?? [:]).sorted { $0.key < $1.key }.map(\.value)
            .joined(separator: "\n")
        let shown = attached.first { $0.id == picture.file }.map { NotePicture.address(of: $0.name) }
        let captured = NoteBlock.blocks(of: Titled(text).body).filter { block in
            guard case .image(let file) = block.kind else { return true }
            return file != shown
        }
        let plain = captured.map(\.text).filter { !$0.isEmpty }.joined(separator: "\n\n")
        return (captured, files, plain)
    }

    public static func isLong(_ aspect: Double) -> Bool {
        aspect < 0.4
    }

    public static func pixels(showing aspect: Double?, scale: CGFloat) -> Int {
        guard let aspect, isLong(aspect) else { return displaySide }
        return min(max(Int((column * scale / aspect).rounded(.up)), displaySide), longestSide)
    }
}
