import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum Thumbnails {
    static func render(_ url: URL, crop: Crop?, maxSide: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int
        else { return nil }
        let region = crop ?? Crop(x: 0, y: 0, width: 1, height: 1)!
        let regionSide = max(region.width * Double(width), region.height * Double(height))
        let scale = min(1, Double(maxSide) / regionSide)
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(1, Int((Double(max(width, height)) * scale).rounded(.up))),
        ] as CFDictionary
        guard let scaled = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
        let rect = CGRect(
            x: region.x * Double(scaled.width), y: region.y * Double(scaled.height),
            width: region.width * Double(scaled.width), height: region.height * Double(scaled.height)
        ).integral
        return scaled.cropping(to: rect)
    }

    static func png(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    static func image(_ data: Data) -> CGImage? {
        CGImageSourceCreateWithData(data as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
    }
}
