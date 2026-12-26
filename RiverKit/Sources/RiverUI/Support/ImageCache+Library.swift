import CoreGraphics
import RiverImages
import RiverLibrary

extension ImageCache {
    public static func image(for file: FileID, maxSide: Int) -> CGImage? {
        image(for: file.rawValue, maxSide: maxSide)
    }

    public static func load(file: FileID, maxSide: Int, from library: any NoteStore) async -> CGImage? {
        await load(file.rawValue, maxSide: maxSide) {
            try? await library.thumbnail(of: file, maxSide: maxSide)
        }
    }
}
