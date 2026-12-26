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
        case unreadable

        public var errorDescription: String? {
            switch self {
            case .folder: "Folders cannot be added."
            case .empty: "This file is empty."
            case .tooLarge: "Files can be up to 50 MB."
            case .unreadable: "This file cannot be read."
            }
        }
    }

    public static let maxBytes = 50_000_000
    static let coverName = "cover.jpg"
    private static let coverSide: CGFloat = 1600

    @concurrent
    package static func process(_ job: ImportJob, in library: Library) async throws -> Bool {
        guard case .file(let asset, let name) = job.source else { throw Failure.unreadable }
        return try await bring(
            library.downloadsDirectory.appending(path: job.originalPath), named: name, asset: asset, into: library,
            notes: job.notes, tags: Set(job.tags), completing: job
        )
    }

    @concurrent
    package static func add(
        _ file: URL, named name: String, in library: Library, notes: String = "", tags: Set<String> = []
    ) async throws -> (item: Item.ID, isNew: Bool) {
        try check(ImportQueue.Original(file: file, name: name))
        let asset = try PhotoImport.key(of: file)
        let isNew = try await bring(file, named: name, asset: asset, into: library, notes: notes, tags: tags)
        guard let item = try await library.read({ try Items.id(ofAsset: asset, $0) }) else { throw Failure.unreadable }
        return (item, isNew)
    }

    private static func bring(
        _ file: URL, named name: String?, asset: String, into library: Library, notes: String, tags: Set<String>,
        completing job: ImportJob? = nil
    ) async throws -> Bool {
        if try name == nil || type(of: file, named: name).conforms(to: .image) {
            let picture = try Data(contentsOf: file, options: .mappedIfSafe)
            if name == nil || isPicture(picture) {
                return try await PhotoImport.bring(picture, asset: asset, into: library, notes: notes, tags: tags, completing: job)
            }
        }
        var job = job
        job?.step = .everything
        do {
            try await store(
                file, named: name, in: library, notes: notes, tags: tags, at: job?.created ?? Date(), completing: job, skipDuplicate: true
            )
            return true
        } catch is DuplicateImport {
            if let job { try await library.finishImport(job) }
            return false
        }
    }

    @concurrent
    @discardableResult
    package static func store(
        _ file: URL, named name: String? = nil, title: String? = nil, in library: Library, source: Item.Source? = nil,
        notes: String = "", tags: Set<String> = [], at date: Date = Date(), completing job: ImportJob? = nil,
        skipDuplicate: Bool = false
    ) async throws -> Item.ID {
        let name = safeName(name ?? file.lastPathComponent)
        let type = try type(of: file, named: name)
        try checkSize(of: file)
        let asset = try PhotoImport.key(of: file)
        let pdf = type.conforms(to: .pdf) ? PDFDocument(url: file) : nil
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("river-file-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let cover = await cover(of: file, type: type, pdf: pdf, in: folder)
        try Task.checkCancellation()
        let names = [pdf.flatMap(PDFTitle.written), title, (name as NSString).deletingPathExtension].compactMap { $0 }.filter { !$0.isEmpty }
        let title = names.first(where: isDescriptive) ?? pdf.flatMap(PDFTitle.heading) ?? names.first ?? name
        return try await library.addFile(
            note: Titled(title: title, body: notes).text, source: source, tags: tags, asset: asset, at: date,
            attaching: (cover.map { [$0] } ?? []) + [Attachment(name: name, type: type.identifier, contents: file)],
            completing: job, skipDuplicate: skipDuplicate
        )
    }

    private static func isDescriptive(_ name: String) -> Bool {
        let words = name.replacing(#/(?i)\.pdf$/#, with: "")
        return words.contains(#/\p{L}{3}/#) && words.wholeMatch(of: #/(?i)(document|download|file|scan|untitled)[\s\d()_-]*/#) == nil
    }

    private static func isPicture(_ data: Data) -> Bool {
        CGImageSourceCreateWithData(data as CFData, nil).map { CGImageSourceGetCount($0) > 0 } == true
    }

    package static func check(_ original: ImportQueue.Original) throws {
        if try original.name != nil && !type(of: original.file, named: original.name).conforms(to: .image) {
            try checkSize(of: original.file)
        }
    }

    private static func checkSize(of file: URL) throws {
        guard try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0 <= maxBytes else { throw Failure.tooLarge }
    }

    private static func type(of file: URL, named name: String?) throws -> UTType {
        let values = try file.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey, .contentTypeKey])
        guard values.isDirectory != true else { throw Failure.folder }
        guard values.fileSize ?? 0 > 0 else { throw Failure.empty }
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

    private static func cover(of file: URL, type: UTType, pdf: PDFDocument?, in folder: URL) async -> Attachment? {
        let found = if let pdf { pdf.page(at: 0).flatMap { picture(of: $0, side: coverSide) } } else { await thumbnail(of: file, type: type) }
        guard let image = found else { return nil }
        let place = folder.appendingPathComponent(coverName)
        let jpeg = UTType.jpeg.identifier
        guard let destination = CGImageDestinationCreateWithURL(place as CFURL, jpeg as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? Attachment(name: coverName, type: jpeg, contents: place) : nil
    }

    static func picture(of page: PDFPage, side: CGFloat) -> CGImage? {
        let image = page.thumbnail(of: CGSize(width: side, height: side), for: .cropBox)
        #if os(macOS)
        return image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        #else
        return image.cgImage
        #endif
    }

    private static func thumbnail(of file: URL, type: UTType) async -> CGImage? {
        if BookFile.canRead(type), let cover = BookFile(file)?.cover(side: coverSide) { return cover }
        let request = QLThumbnailGenerator.Request(
            fileAt: file, size: CGSize(width: coverSide, height: coverSide), scale: 1, representationTypes: .thumbnail
        )
        request.contentType = type
        return try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).cgImage
    }
}

struct DuplicateImport: Error {}

extension Array where Element == FileInfo {
    public var original: FileInfo? {
        originals.first
    }

    package var originals: [FileInfo] {
        filter { $0.name != FileImport.coverName }
    }
}
