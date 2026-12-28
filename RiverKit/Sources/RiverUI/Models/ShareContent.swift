#if os(macOS)
import AppKit
#else
import UIKit
#endif
import RiverLibrary

@MainActor
public protocol Shareable: AnyObject {
    var shareSheet: ShareSheet { get }
    var shareContent: ShareContent { get }
    var isSharing: Bool { get }
    var canShare: Bool { get }
    func toggleSharing()
    func closeSharing()
}

public struct ShareContent {
    struct Picture {
        static let longestSide = 8192

        let file: FileID
        let item: Item.ID
        let store: any NoteStore

        @MainActor
        func load() async -> CGImage? {
            let files = try? await store.files(of: item)
            if let image = await files?.first(where: { $0.id == file })?.image(maxSide: Self.longestSide) {
                return image
            }
            return try? await store.thumbnail(of: file, maxSide: PreparedCapture.displaySide)
        }

        @MainActor
        func copy() async -> Bool {
            guard let image = await load() else { return false }
            Clipboard.copy(image)
            return true
        }
    }

    var text = ""
    var image: Picture?
    var link: URL?
    var file: URL?
    var export: NoteExport?

    var hasText: Bool { !text.allSatisfy(\.isWhitespace) }
    var isEmpty: Bool { !hasText && image == nil && link == nil && file == nil }

    @MainActor
    func items() async -> [Any] {
        if let file {
            return [file]
        }
        if let link {
            return [link]
        }
        if let image {
            guard let loaded = await image.load() else { return [] }
            #if os(macOS)
            return [NSImage(cgImage: loaded, size: NSSize(width: loaded.width, height: loaded.height))]
            #else
            return [UIImage(cgImage: loaded)]
            #endif
        }
        return hasText ? [text] : []
    }
}
