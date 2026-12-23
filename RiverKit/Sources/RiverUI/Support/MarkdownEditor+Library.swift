import RiverEditor
import RiverLibrary
import SwiftUI

extension MarkdownEditor {
    public init(
        text: Binding<String>,
        title: Binding<String>,
        isLoaded: Bool,
        arePicturesLoaded: Bool,
        pictures: [String: EditorPicture],
        coverPicture: String? = nil,
        openCover: (() -> Void)? = nil,
        bottomInset: CGFloat = 120,
        library: Library? = nil,
        loadThumbnail: EditorThumbnailLoader? = nil,
        controller: Controller,
        prepared: EditorWebView?,
        shown: @escaping () -> Void
    ) {
        self.init(
            text: text,
            title: title,
            isLoaded: isLoaded,
            areImagesLoaded: arePicturesLoaded,
            images: pictures.mapValues(\.image),
            cover: coverPicture,
            openCover: openCover,
            bottomInset: bottomInset,
            loadImage: EditorPicture.loader(for: pictures, library: library, loadThumbnail: loadThumbnail),
            controller: controller,
            prepared: prepared,
            shown: shown
        )
    }
}

extension EditorWebView {
    public func load(
        pictures: [String: EditorPicture],
        cover: String? = nil,
        title: String,
        text: String,
        bottomInset: CGFloat = 120,
        library: Library? = nil,
        loadThumbnail: EditorThumbnailLoader? = nil
    ) async {
        await load(
            images: pictures.mapValues(\.image),
            cover: cover,
            title: title,
            text: text,
            bottomInset: bottomInset,
            loadImage: EditorPicture.loader(for: pictures, library: library, loadThumbnail: loadThumbnail)
        )
    }
}
