package import CoreGraphics
import CryptoKit
public import Foundation
import ImageIO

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
        guard let source = CGImageSourceCreateWithData(original as CFData, nil) else { throw Failure.unreadable }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        guard let image = upright(source, properties) else { throw Failure.unreadable }
        async let words = recognize(image)
        let fitted = min(scale, Double(longestStored) / Double(max(image.width, image.height)))
        let picture = try await CatchEncoder.encode(image, scale: fitted, quality: quality)
        let text = TextLines.clean(await words)
        return PreparedImport(
            record: CatchRecord(source: nil, type: picture.type), picture: picture, text: text, added: added,
            asset: asset ?? key(of: original)
        )
    }

    private static func upright(_ source: CGImageSource, _ properties: [CFString: Any]?) -> CGImage? {
        let orientation = properties?[kCGImagePropertyOrientation] as? Int ?? 1
        guard let width = properties?[kCGImagePropertyPixelWidth] as? Int,
              let height = properties?[kCGImagePropertyPixelHeight] as? Int,
              orientation != 1 || max(width, height) > longestRead
        else {
            return CGImageSourceCreateImageAtIndex(source, 0, nil)
        }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: min(max(width, height), longestRead),
        ] as CFDictionary)
    }

    @discardableResult
    public static func store(_ prepared: PreparedImport, in library: Library) async throws -> (item: Item.ID, file: FileID) {
        try await store(prepared, in: library, completing: nil, skipDuplicate: false)
    }

    @concurrent
    package static func process(_ job: ImportJob, in library: Library) async throws -> Bool {
        guard case .image(let asset) = job.source else { throw Failure.unreadable }
        let file = library.downloadsDirectory.appending(path: job.originalPath)
        let original = try Data(contentsOf: file, options: .mappedIfSafe)
        return try await bring(original, asset: asset, into: library, completing: job)
    }

    @concurrent
    static func bring(
        _ original: Data, asset: String, into library: Library, tags: Set<String> = [], completing job: ImportJob? = nil
    ) async throws -> Bool {
        try Task.checkCancellation()
        if try await library.read({ try Items.containsAsset($0, asset) }) {
            if let job { try await library.finishImport(job) }
            return false
        }
        let prepared = try await prepare(
            original, added: job?.created ?? Date(), asset: asset, recognize: CatchEncoder.recognizeText(in:)
        )
        do {
            _ = try await store(prepared, in: library, tags: tags, completing: job, skipDuplicate: true)
            return true
        } catch is Duplicate {
            if let job { try await library.finishImport(job) }
            return false
        }
    }

    struct Duplicate: Error {}

    private static func store(
        _ prepared: PreparedImport, in library: Library, tags: Set<String> = [], completing job: ImportJob?, skipDuplicate: Bool
    ) async throws -> (item: Item.ID, file: FileID) {
        defer { try? FileManager.default.removeItem(at: prepared.picture.file) }
        try Task.checkCancellation()
        return try await library.add(
            .unembedded(prepared.record.note(prepared.text)), kind: .picture, title: prepared.record.title(), notes: job?.notes ?? "",
            source: prepared.record.source, tags: tags.union(job?.tags ?? []), asset: prepared.asset, at: prepared.added,
            attaching: prepared.record.attachment(prepared.picture), additionalAttachments: [], completing: job, skipDuplicate: skipDuplicate
        )
    }
}
