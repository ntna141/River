public import CoreGraphics
public import Foundation
import ImageIO
public import UniformTypeIdentifiers
import Vision

public struct EncodedCatch: Sendable {
    public let file: URL
    public let type: UTType

    public init(file: URL, type: UTType = .heic) {
        self.file = file
        self.type = type
    }
}

public struct RecognizedLine: Equatable, Sendable {
    public let text: String
    public let box: CGRect

    public init(text: String, box: CGRect) {
        self.text = text
        self.box = box
    }

    package init(text: String, visionBox: CGRect) {
        self.init(text: text, box: CGRect(x: visionBox.minX, y: 1 - visionBox.maxY, width: visionBox.width, height: visionBox.height))
    }
}

public enum CatchEncoder {
    public enum Failure: Error {
        case encoding
    }

    public static let quality = 0.85

    @concurrent
    public static func encode(_ image: CGImage, scale: Double = 1, quality: Double = CatchEncoder.quality) async throws -> EncodedCatch {
        let image = scaled(image, by: scale) ?? image
        if let bytes = try? data(image, as: .heic, quality: quality) {
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).heic")
            try bytes.write(to: file)
            return EncodedCatch(file: file, type: .heic)
        }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).png")
        try data(image, as: .png).write(to: file)
        return EncodedCatch(file: file, type: .png)
    }

    @concurrent
    public static func encode(data raw: Data) async throws -> EncodedCatch {
        if let source = CGImageSourceCreateWithData(raw as CFData, nil),
           let image = CGImageSourceCreateImageAtIndex(source, 0, nil) {
            return try await encode(image)
        }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).png")
        try raw.write(to: file)
        return EncodedCatch(file: file, type: .png)
    }

    @concurrent
    public static func encode(picture raw: Data) async throws -> EncodedCatch {
        guard let source = CGImageSourceCreateWithData(raw as CFData, nil),
              let type = CGImageSourceGetType(source).flatMap({ UTType($0 as String) }), type.conforms(to: .image),
              let shape = Thumbnails.shape(of: source)
        else { throw Failure.encoding }
        if [.png, .tiff, .bmp].contains(type), shape.frames == 1, shape.isUpright {
            return try await encode(data: raw)
        }
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString).appendingPathExtension(for: type)
        try raw.write(to: file)
        return EncodedCatch(file: file, type: type)
    }

    @concurrent
    public static func recognizeLines(in image: CGImage) async -> [RecognizedLine] {
        (try? await readLines(in: image)) ?? []
    }

    @concurrent
    static func readLines(in image: CGImage) async throws -> [RecognizedLine] {
        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        let observations = try await request.perform(on: image)
        return observations.compactMap { observation in
            guard let text = observation.topCandidates(1).first?.string else { return nil }
            return RecognizedLine(text: text, visionBox: observation.boundingBox.cgRect)
        }
    }

    @concurrent
    public static func recognizeText(in image: CGImage) async -> String {
        (try? await readText(in: image)) ?? ""
    }

    @concurrent
    package static func readText(in image: CGImage) async throws -> String {
        TextLines.clean(try await readLines(in: image).map(\.text).joined(separator: "\n"))
    }

    static func scaled(_ image: CGImage, by scale: Double) -> CGImage? {
        guard scale > 0, scale < 1 else { return nil }
        let width = max(1, Int((Double(image.width) * scale).rounded()))
        let height = max(1, Int((Double(image.height) * scale).rounded()))
        let opaque = [.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
        let alpha: CGImageAlphaInfo = opaque ? .noneSkipLast : .premultipliedLast
        let spaces = [image.colorSpace, CGColorSpace(name: CGColorSpace.sRGB)].compactMap { $0 }.filter { $0.model == .rgb }
        for space in spaces {
            guard let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: alpha.rawValue
            ) else { continue }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return context.makeImage()
        }
        return nil
    }

    private static func data(_ image: CGImage, as type: UTType, quality: Double? = nil) throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else {
            throw Failure.encoding
        }
        let options = quality.map { [kCGImageDestinationLossyCompressionQuality: $0] as CFDictionary }
        CGImageDestinationAddImage(destination, image, options)
        guard CGImageDestinationFinalize(destination) else { throw Failure.encoding }
        return data as Data
    }
}
