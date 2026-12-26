package import CoreGraphics
import CryptoKit
public import Foundation
import GRDB
import ImageIO
import UniformTypeIdentifiers

public struct PreparedImport: Sendable {
    public let record: CatchRecord
    public let picture: EncodedCatch
    public let text: String
    public let added: Date
    public let asset: String

    public init(record: CatchRecord, picture: EncodedCatch, text: String, added: Date, asset: String) {
        self.record = record
        self.picture = picture
        self.text = text
        self.added = added
        self.asset = asset
    }
}

public enum PhotoImport {
    public enum Failure: Error {
        case unreadable
    }

    public static let scale = 2.0 / 3
    public static let quality = 0.45
    public static let longestRead = 4096
    public static let longestStored = 2048
    static let smallPixels: CGFloat = 6_000_000

    public static func key(of original: Data) -> String {
        SHA256.hash(data: original).map { String(format: "%02x", $0) }.joined()
    }

    static func key(of file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hash = SHA256()
        while let block = try handle.read(upToCount: 256 * 1024), !block.isEmpty {
            try Task.checkCancellation()
            hash.update(data: block)
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    public static func prepare(_ original: Data, added: Date = Date()) async throws -> PreparedImport {
        try await prepare(original, added: added, recognize: CatchEncoder.recognizeText(in:))
    }

    @concurrent
    package static func prepare(
        _ original: Data, added: Date, asset: String? = nil, recognize: @Sendable (CGImage) async -> String
    ) async throws -> PreparedImport {
        let image = try upright(original)
        async let words = recognize(image)
        let fitted = min(scale, Double(longestStored) / Double(max(image.width, image.height)))
        let picture = try await CatchEncoder.encode(image, scale: fitted, quality: quality)
        let text = await words
        return PreparedImport(
            record: CatchRecord(source: nil, type: picture.type), picture: picture, text: text, added: added,
            asset: asset ?? key(of: original)
        )
    }

    @concurrent
    static func prepareWithoutText(_ original: Data, added: Date, asset: String) async throws -> PreparedImport {
        let picture = try await CatchEncoder.encode(try shrunk(original), quality: quality)
        return PreparedImport(record: CatchRecord(source: nil, type: picture.type), picture: picture, text: "", added: added, asset: asset)
    }

    static func isSmall(_ file: URL) -> Bool {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil), let size = Thumbnails.shape(of: source)?.size
        else { return false }
        return size.width * size.height <= smallPixels
    }

    private static func shrunk(_ original: Data) throws -> CGImage {
        guard let source = CGImageSourceCreateWithData(original as CFData, nil), let size = Thumbnails.shape(of: source)?.size
        else { throw Failure.unreadable }
        let longest = max(size.width, size.height)
        let stored = min(longest * scale, Double(longestStored))
        let cheap = [2, 4, 8].map { longest / $0 }.first { $0 <= stored && $0 > stored * 0.95 }
        return try thumbnail(of: source, side: max(1, (cheap ?? stored).rounded()))
    }

    private static func upright(_ original: Data) throws -> CGImage {
        guard let source = CGImageSourceCreateWithData(original as CFData, nil) else { throw Failure.unreadable }
        if let shape = Thumbnails.shape(of: source) {
            let longest = max(shape.size.width, shape.size.height)
            if !shape.isUpright || longest > Double(longestRead) {
                return try thumbnail(of: source, side: min(longest, Double(longestRead)))
            }
        }
        guard let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw Failure.unreadable }
        return image
    }

    private static func thumbnail(of source: CGImageSource, side: Double) throws -> CGImage {
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(side),
        ] as CFDictionary) else { throw Failure.unreadable }
        return image
    }

    static func unread(_ db: Database, asset: String) throws -> (picture: StoredFile, record: CatchRecord)? {
        guard let item = try Items.id(ofAsset: asset, db), let id = try Files.picture(db, of: item)?.file,
              let picture = try Files.file(db, id)
        else { return nil }
        let record = CatchRecord(source: nil, type: UTType(picture.type) ?? .heic)
        let text = try Files.text(db, of: id)
        return text.isEmpty || text == [0: record.header] ? (picture, record) : nil
    }

    @discardableResult
    public static func store(_ prepared: PreparedImport, in library: Library) async throws -> (item: Item.ID, file: FileID) {
        try await store(prepared, in: library, completing: nil, skipDuplicate: false)
    }

    @concurrent
    static func bring(
        _ original: Data, asset: String, into library: Library, notes: String = "", tags: Set<String> = [],
        completing job: ImportJob? = nil
    ) async throws -> Bool {
        try Task.checkCancellation()
        if try await library.read({ try Items.containsAsset($0, asset) }) {
            guard let job else { return false }
            guard job.step != .saving, try await library.read({ try unread($0, asset: asset) != nil }) else {
                try await library.finishImport(job)
                return false
            }
            let image = try upright(original)
            let words = job.step == .reading ? try await CatchEncoder.readText(in: image) : await CatchEncoder.recognizeText(in: image)
            try Task.checkCancellation()
            try await library.finishImport(job, words: words, ofAsset: asset)
            return !words.isEmpty
        }
        let added = job?.created ?? Date()
        let prepared = job?.step == .saving
            ? try await prepareWithoutText(original, added: added, asset: asset)
            : try await prepare(original, added: added, asset: asset, recognize: CatchEncoder.recognizeText(in:))
        do {
            _ = try await store(prepared, in: library, notes: notes, tags: tags, completing: job, skipDuplicate: true)
            return true
        } catch is DuplicateImport {
            if let job { try await library.finishImport(job) }
            return false
        }
    }

    private static func store(
        _ prepared: PreparedImport, in library: Library, notes: String = "", tags: Set<String> = [], completing job: ImportJob?,
        skipDuplicate: Bool
    ) async throws -> (item: Item.ID, file: FileID) {
        defer { try? FileManager.default.removeItem(at: prepared.picture.file) }
        try Task.checkCancellation()
        return try await library.add(
            .unembedded(prepared.record.note(prepared.text)), kind: .picture, title: prepared.record.title(), notes: notes,
            source: prepared.record.source, tags: tags, asset: prepared.asset, at: prepared.added,
            attaching: prepared.record.attachment(prepared.picture), additionalAttachments: [], completing: job, skipDuplicate: skipDuplicate
        )
    }
}
