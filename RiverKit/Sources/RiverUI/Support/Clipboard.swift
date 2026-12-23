import CoreGraphics
#if os(macOS)
import AppKit
#else
import UIKit
#endif

@MainActor
public enum Clipboard {
    public static func copy(_ string: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(string, forType: .string)
        #else
        UIPasteboard.general.string = string
        #endif
    }

    public static func copy(_ image: CGImage) {
        #if os(macOS)
        let platformImage = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([platformImage])
        #else
        UIPasteboard.general.image = UIImage(cgImage: image)
        #endif
    }
}
