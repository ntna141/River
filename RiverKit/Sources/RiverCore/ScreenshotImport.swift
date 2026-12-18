import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import RiverKit

public struct PreparedImport: Sendable {
    public let record: CatchRecord
    public let picture: EncodedCatch
    public let text: String
    public let taken: Date
    public let asset: String
    public let cloudAsset: String?

    public init(record: CatchRecord, picture: EncodedCatch, text: String, taken: Date, asset: String, cloudAsset: String?) {
        self.record = record
        self.picture = picture
        self.text = text
        self.taken = taken
        self.asset = asset
        self.cloudAsset = cloudAsset
    }
}

public enum ScreenshotImport {
    public enum Failure: Error {
        case unreadable
    }

    public static let scale = 2.0 / 3
    public static let quality = 0.45

    public static func key(of original: Data) -> String {
        SHA256.hash(data: original).map { String(format: "%02x", $0) }.joined()
    }

    public static func prepare(_ original: Data, taken: Date, cloudAsset: String?) async throws -> PreparedImport {
        try await prepare(original, taken: taken, cloudAsset: cloudAsset, recognize: CatchEncoder.recognizeText(in:))
    }

    @concurrent
    package static func prepare(
        _ original: Data, taken: Date, cloudAsset: String?, recognize: @Sendable (CGImage) async -> String
    ) async throws -> PreparedImport {
        guard let source = CGImageSourceCreateWithData(original as CFData, nil), let image = upright(source) else {
            throw Failure.unreadable
        }
        async let words = recognize(image)
        let picture = try await CatchEncoder.encode(image, scale: scale, quality: quality)
        let text = PageText.clean(await words)
        return PreparedImport(
            record: CatchRecord(source: nil, type: picture.type), picture: picture, text: text, taken: taken,
            asset: key(of: original), cloudAsset: cloudAsset
        )
    }

    private static func upright(_ source: CGImageSource) -> CGImage? {
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        guard let orientation = properties?[kCGImagePropertyOrientation] as? Int, orientation != 1,
              let width = properties?[kCGImagePropertyPixelWidth] as? Int,
              let height = properties?[kCGImagePropertyPixelHeight] as? Int
        else {
            return CGImageSourceCreateImageAtIndex(source, 0, nil)
        }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(width, height),
        ] as CFDictionary)
    }

    @discardableResult
    public static func store(_ prepared: PreparedImport, in library: Library) async throws -> (item: Item.ID, file: FileID) {
        defer { try? FileManager.default.removeItem(at: prepared.picture.file) }
        return try await library.add(
            .unembedded(prepared.record.note(prepared.text)), kind: .picture, title: prepared.record.title(),
            source: prepared.record.source, asset: prepared.asset, cloudAsset: prepared.cloudAsset, at: prepared.taken,
            attaching: prepared.record.attachment(prepared.picture)
        )
    }
}
