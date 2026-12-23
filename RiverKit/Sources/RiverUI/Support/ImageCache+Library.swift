import CoreGraphics
import RiverImages
import RiverLibrary

extension ImageCache {
    public static func hasImage(for file: FileID, maxSide: Int) -> Bool {
        hasImage(for: file.rawValue, maxSide: maxSide)
    }

    public static func image(for file: FileID, maxSide: Int) -> CGImage? {
        image(for: file.rawValue, maxSide: maxSide)
    }

    public static func load(file: FileID, maxSide: Int, from library: Library) async -> CGImage? {
        await load(file.rawValue, maxSide: maxSide) {
            try? await library.thumbnail(of: file, maxSide: maxSide)
        }
    }

    public static func load(
        file: FileID, maxSide: Int, fetch: @escaping @Sendable (FileID, Int) async -> CGImage?
    ) async -> CGImage? {
        await load(file.rawValue, maxSide: maxSide) { await fetch(file, maxSide) }
    }

    public static func prefetch(file: FileID, maxSide: Int, from library: Library) async {
        await prefetch(file.rawValue, maxSide: maxSide) {
            try? await library.thumbnail(of: file, maxSide: maxSide)
        }
    }

    public static func prefetch(
        file: FileID, maxSide: Int, fetch: @escaping @Sendable (FileID, Int) async -> CGImage?
    ) async {
        await prefetch(file.rawValue, maxSide: maxSide) { await fetch(file, maxSide) }
    }
}
