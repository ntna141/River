#if os(macOS)
import AppKit

@MainActor
func save(_ view: NSView, to file: URL) throws {
    let width = Int(view.bounds.width * 2)
    let height = Int(view.bounds.height * 2)
    guard let layer = view.layer, let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { throw Wrong(reason: "the picture could not be drawn") }
    context.translateBy(x: 0, y: CGFloat(height))
    context.scaleBy(x: 2, y: -2)
    layer.render(in: context)
    guard let image = context.makeImage(), let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
        throw Wrong(reason: "the picture could not be saved")
    }
    try data.write(to: file)
}
#endif
