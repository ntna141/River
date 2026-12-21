public import CoreGraphics
public import Foundation
import ImageIO
#if os(iOS)
import UIKit
#endif
import UniformTypeIdentifiers

public struct ImageShape: Equatable, Sendable {
    public let size: CGSize
    public let frames: Int
    let isUpright: Bool
}

public struct EncodedImage: Equatable, Sendable {
    public let data: Data
    public let type: String
}

extension FileInfo {
    public func imageShape() -> ImageShape? {
        guard case .local(let url, _) = contents, let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let whole = Thumbnails.shape(of: source)
        else { return nil }
        return ImageShape(
            size: CGSize(width: whole.size.width * (crop?.width ?? 1), height: whole.size.height * (crop?.height ?? 1)),
            frames: whole.frames, isUpright: whole.isUpright
        )
    }
}

enum Thumbnails {
    static let pngType = UTType.png.identifier
    static let jpegType = UTType.jpeg.identifier
    static let heicType = UTType.heic.identifier
    static let largestCachedSide = 1200
    static let cached = [(ending: "jpg", type: jpegType), (ending: "heic", type: heicType), (ending: "png", type: pngType)]
    private static let quality = 0.85
    private static let displayColorSpace: CGColorSpace = {
        #if os(macOS)
        return CGDisplayCopyColorSpace(CGMainDisplayID())
        #else
        return CGColorSpace(name: CGColorSpace.sRGB)!
        #endif
    }()

    static func decodedForDisplay(_ image: CGImage) -> CGImage {
        #if os(iOS)
        return UIImage(cgImage: image).preparingForDisplay()?.cgImage ?? image
        #else
        let width = image.width
        let height = image.height
        guard width > 0, height > 0 else { return image }
        let alpha = image.alphaInfo
        let isOpaque = alpha == .none || alpha == .noneSkipFirst || alpha == .noneSkipLast
        let targetAlpha: CGImageAlphaInfo = isOpaque ? .noneSkipFirst : .premultipliedFirst
        let bitmapInfo = targetAlpha.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        if image.bitsPerComponent == 8,
           image.bitsPerPixel == 32,
           image.bitmapInfo.rawValue == bitmapInfo,
           image.colorSpace == displayColorSpace {
            return image
        }
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: displayColorSpace, bitmapInfo: bitmapInfo
        ) else { return image }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage() ?? image
        #endif
    }

    static func shape(of source: CGImageSource) -> ImageShape? {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Double,
              let height = properties[kCGImagePropertyPixelHeight] as? Double, width > 0, height > 0
        else { return nil }
        let orientation = properties[kCGImagePropertyOrientation] as? Int ?? 1
        return ImageShape(
            size: (5...8).contains(orientation) ? CGSize(width: height, height: width) : CGSize(width: width, height: height),
            frames: CGImageSourceGetCount(source), isUpright: orientation == 1
        )
    }

    static func render(_ url: URL, crop: Crop?, maxSide: Int) -> CGImage? {
        autoreleasepool {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let whole = shape(of: source)?.size else { return nil }
            let region = crop ?? Crop(x: 0, y: 0, width: 1, height: 1)!
            let regionSide = max(region.width * whole.width, region.height * whole.height)
            let scale = min(1, Double(maxSide) / regionSide)
            let options = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: false,
                kCGImageSourceShouldCache: false,
                kCGImageSourceThumbnailMaxPixelSize: max(1, Int((max(whole.width, whole.height) * scale).rounded(.up))),
            ] as CFDictionary
            guard let scaled = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
            #if os(iOS)
            if crop == nil {
                return decodedForDisplay(scaled)
            }
            #endif
            let rect = CGRect(
                x: region.x * Double(scaled.width), y: region.y * Double(scaled.height),
                width: region.width * Double(scaled.width), height: region.height * Double(scaled.height)
            ).integral
            let outWidth = Int(rect.width)
            let outHeight = Int(rect.height)
            guard outWidth > 0, outHeight > 0 else { return nil }
            let alpha = scaled.alphaInfo
            let isOpaque = alpha == .none || alpha == .noneSkipFirst || alpha == .noneSkipLast
            let targetAlpha: CGImageAlphaInfo = isOpaque ? .noneSkipFirst : .premultipliedFirst
            let bitmapInfo = targetAlpha.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            #if os(iOS)
            let colorSpace = scaled.colorSpace?.model == .rgb ? scaled.colorSpace! : displayColorSpace
            #else
            let colorSpace = displayColorSpace
            #endif
            guard let context = CGContext(
                data: nil, width: outWidth, height: outHeight, bitsPerComponent: 8, bytesPerRow: 0,
                space: colorSpace, bitmapInfo: bitmapInfo
            ) else {
                return scaled.cropping(to: rect)
            }
            let drawRect = CGRect(
                x: -rect.minX,
                y: -(CGFloat(scaled.height) - rect.maxY),
                width: CGFloat(scaled.width),
                height: CGFloat(scaled.height)
            )
            context.draw(scaled, in: drawRect)
            return context.makeImage() ?? scaled.cropping(to: rect)
        }
    }

    static func fitsOriginal(_ url: URL, maxSide: Int) -> Bool {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let shape = shape(of: source) else {
            return false
        }
        return shape.frames == 1 && shape.isUpright && max(shape.size.width, shape.size.height) <= Double(maxSide)
    }

    static func original(_ url: URL, fitting maxSide: Int) -> EncodedImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let shape = shape(of: source),
              shape.frames == 1, shape.isUpright, max(shape.size.width, shape.size.height) <= Double(maxSide),
              let type = CGImageSourceGetType(source), let data = try? Data(contentsOf: url, options: .mappedIfSafe)
        else { return nil }
        return EncodedImage(data: data, type: type as String)
    }

    static func encode(_ image: CGImage) -> EncodedImage? {
        let opaque = [.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
        return encode(image, as: opaque ? jpegType : heicType) ?? encode(image, as: pngType)
    }

    private static func encode(_ image: CGImage, as type: String) -> EncodedImage? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, type as CFString, 1, nil) else {
            return nil
        }
        let options = type == pngType ? nil : [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary
        CGImageDestinationAddImage(destination, image, options)
        return CGImageDestinationFinalize(destination) ? EncodedImage(data: data as Data, type: type) : nil
    }

    static func fileExtension(for type: String) -> String {
        cached.first { $0.type == type }?.ending ?? "png"
    }

    static func image(_ data: Data) -> CGImage? {
        autoreleasepool {
            let options = [kCGImageSourceShouldCacheImmediately: false, kCGImageSourceShouldCache: false] as CFDictionary
            return CGImageSourceCreateWithData(data as CFData, nil)
                .flatMap { CGImageSourceCreateImageAtIndex($0, 0, options) }
                .map(decodedForDisplay)
        }
    }

    static func image(at url: URL) -> CGImage? {
        autoreleasepool {
            let options = [kCGImageSourceShouldCacheImmediately: false, kCGImageSourceShouldCache: false] as CFDictionary
            return CGImageSourceCreateWithURL(url as CFURL, nil)
                .flatMap { CGImageSourceCreateImageAtIndex($0, 0, options) }
                .map(decodedForDisplay)
        }
    }
}
