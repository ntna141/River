import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import RiverKit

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

    public static func prepare(_ original: Data, added: Date = Date()) async throws -> PreparedImport {
        try await prepare(original, added: added, recognize: CatchEncoder.recognizeText(in:))
    }

    @concurrent
    package static func prepare(
        _ original: Data, added: Date, recognize: @Sendable (CGImage) async -> String
    ) async throws -> PreparedImport {
        guard let source = CGImageSourceCreateWithData(original as CFData, nil) else { throw Failure.unreadable }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        guard let image = upright(source, properties) else { throw Failure.unreadable }
        async let words = recognize(image)
        let fitted = min(scale, Double(longestStored) / Double(max(image.width, image.height)))
        let picture = try await CatchEncoder.encode(image, scale: fitted, quality: quality)
        let text = PageText.clean(await words)
        return PreparedImport(
            record: CatchRecord(source: nil, type: picture.type), picture: picture, text: text, added: added,
            asset: key(of: original)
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
        defer { try? FileManager.default.removeItem(at: prepared.picture.file) }
        return try await library.add(
            .unembedded(prepared.record.note(prepared.text)), kind: .picture, title: prepared.record.title(),
            source: prepared.record.source, asset: prepared.asset, at: prepared.added,
            attaching: prepared.record.attachment(prepared.picture)
        )
    }
}
