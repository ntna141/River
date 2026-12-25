import CoreGraphics
public import Foundation
import ImageIO
import PDFKit
import QuickLookThumbnailing
import UniformTypeIdentifiers

public enum FileImport {
    public enum Failure: LocalizedError, Equatable {
        case folder
        case empty
        case tooLarge

        public var errorDescription: String? {
            switch self {
            case .folder: "Folders cannot be added."
            case .empty: "This file is empty."
            case .tooLarge: "Files can be up to 50 MB."
            }
        }
    }

    public static let maxBytes = 50_000_000
    static let coverName = "cover.jpg"
    private static let coverSide: CGFloat = 1600

    @concurrent
    public static func bring(_ file: URL, into library: Library, tags: Set<String> = []) async throws {
        let type = try check(file)
        if type.conforms(to: .image), let picture = try? Data(contentsOf: file, options: .mappedIfSafe), isPicture(picture) {
            _ = try await PhotoImport.bring(picture, asset: PhotoImport.key(of: picture), into: library, tags: tags)
            return
        }
        try await store(file, in: library, tags: tags)
    }

    @concurrent
    @discardableResult
    package static func store(
        _ file: URL, named name: String? = nil, title: String? = nil, in library: Library, source: Item.Source? = nil,
        notes: String = "", tags: Set<String> = [], at date: Date = Date(), completing job: ImportJob? = nil
    ) async throws -> Item.ID {
        let name = safeName(name ?? file.lastPathComponent)
        let type = try check(file, named: name)
        let text = try FileText(of: file, type: type)
        try Task.checkCancellation()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("river-file-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let cover = await cover(of: file, type: type, in: folder)
        try Task.checkCancellation()
        let names = [text.title, title, (name as NSString).deletingPathExtension].compactMap { $0 }.filter { !$0.isEmpty }
        let title = names.first(where: isDescriptive) ?? (type.conforms(to: .pdf) ? FileText.heading(of: file) : nil) ?? names.first ?? name
        return try await library.addFile(
            note: Titled(title: title, body: notes).text, source: source, tags: tags, at: date,
            attaching: (cover.map { [$0] } ?? []) + [Attachment(name: name, type: type.identifier, contents: file, pages: text.pages)],
            completing: job
        )
    }

    private static func isDescriptive(_ name: String) -> Bool {
        let words = name.replacing(#/(?i)\.pdf$/#, with: "")
        return words.contains(#/\p{L}{3}/#) && words.wholeMatch(of: #/(?i)(document|download|file|scan|untitled)[\s\d()_-]*/#) == nil
    }

    private static func isPicture(_ data: Data) -> Bool {
        CGImageSourceCreateWithData(data as CFData, nil).map { CGImageSourceGetCount($0) > 0 } == true
    }

    private static func check(_ file: URL, named name: String? = nil) throws -> UTType {
        let values = try file.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey, .contentTypeKey])
        guard values.isDirectory != true else { throw Failure.folder }
        let size = values.fileSize ?? 0
        guard size > 0 else { throw Failure.empty }
        guard size <= maxBytes else { throw Failure.tooLarge }
        let ending = ((name ?? file.lastPathComponent) as NSString).pathExtension
        return UTType(filenameExtension: ending) ?? values.contentType ?? .data
    }

    package static func pdfName(_ url: URL?) -> String {
        guard let url, url.pathExtension.lowercased() == "pdf" else { return "document.pdf" }
        return url.lastPathComponent
    }

    static func safeName(_ name: String) -> String {
        name == coverName || name.wholeMatch(of: #/image-[0-9].*/#) != nil ? "File \(name)" : name
    }

    private static func cover(of file: URL, type: UTType, in folder: URL) async -> Attachment? {
        let found = type.conforms(to: .pdf) ? firstPage(of: file) : await thumbnail(of: file)
        guard let image = found else { return nil }
        let place = folder.appendingPathComponent(coverName)
        let jpeg = UTType.jpeg.identifier
        guard let destination = CGImageDestinationCreateWithURL(place as CFURL, jpeg as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? Attachment(name: coverName, type: jpeg, contents: place) : nil
    }

    private static func firstPage(of file: URL) -> CGImage? {
        guard let document = PDFDocument(url: file), let page = document.page(at: 0) else { return nil }
        return withExtendedLifetime(document) { picture(of: page, side: coverSide) }
    }

    static func picture(of page: PDFPage, side: CGFloat) -> CGImage? {
        let image = page.thumbnail(of: CGSize(width: side, height: side), for: .cropBox)
        #if os(macOS)
        return image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        #else
        return image.cgImage
        #endif
    }

    private static func thumbnail(of file: URL) async -> CGImage? {
        let request = QLThumbnailGenerator.Request(
            fileAt: file, size: CGSize(width: coverSide, height: coverSide), scale: 1, representationTypes: .thumbnail
        )
        return try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).cgImage
    }
}

extension Array where Element == FileInfo {
    public var original: FileInfo? {
        first { $0.name != FileImport.coverName }
    }
}
