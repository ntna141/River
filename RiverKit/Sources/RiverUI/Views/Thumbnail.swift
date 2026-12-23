import RiverDesign
import RiverImages
import RiverLibrary
import SwiftUI

public struct Thumbnail: View {
    public let library: Library
    public let file: FileID
    public let maxSide: Int

    public init(library: Library, file: FileID, maxSide: Int) {
        self.library = library
        self.file = file
        self.maxSide = maxSide
    }

    public var body: some View {
        ThumbnailContent(library: library, file: file, maxSide: maxSide)
            .id(file)
            .id(maxSide)
    }
}

private struct ThumbnailContent: View {
    let library: Library
    let file: FileID
    let maxSide: Int
    @State private var image: CGImage?

    var body: some View {
        if let displayed = image ?? ImageCache.image(for: file, maxSide: maxSide) {
            Image(decorative: displayed, scale: 1)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .onDisappear { image = nil }
        } else {
            Palette.chip
                .task {
                    let loaded = await ImageCache.load(file: file, maxSide: maxSide, from: library)
                    if !Task.isCancelled { image = loaded }
                }
        }
    }
}
