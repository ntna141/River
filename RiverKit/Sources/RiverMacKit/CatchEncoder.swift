#if os(macOS)
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision

public struct EncodedCatch: Sendable {
    public let file: URL
    public let type: UTType

    public init(file: URL, type: UTType = .heic) {
        self.file = file
        self.type = type
    }
}

public enum CatchEncoder {
    public enum Failure: Error {
        case encoding
    }

    private static let quality = 0.85

    @concurrent
    public static func encode(_ image: CGImage) async throws -> EncodedCatch {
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
    public static func recognizeText(in image: CGImage) async -> String {
        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        guard let observations = try? await request.perform(on: image) else { return "" }
        return observations.compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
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
#endif
