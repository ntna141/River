import RiverEditor
import RiverLibrary
import SwiftUI

extension MarkdownEditor {
    public init(
        text: Binding<String>,
        title: Binding<String>,
        joinsTitle: Bool = false,
        isLoaded: Bool,
        arePicturesLoaded: Bool,
        pictures: [String: EditorPicture],
        coverPicture: String? = nil,
        openCover: (() -> Void)? = nil,
        bottomInset: CGFloat = 120,
        library: Library? = nil,
        loadThumbnail: EditorThumbnailLoader? = nil,
        addPicture: @escaping EditorImageAdder,
        copyPicture: EditorImageCopier? = nil,
        controller: Controller,
        prepared: PreparedEditor? = nil,
        shown: @escaping () -> Void
    ) {
        self.init(
            text: text,
            title: title,
            joinsTitle: joinsTitle,
            isLoaded: isLoaded,
            areImagesLoaded: arePicturesLoaded,
            images: pictures.mapValues(\.image),
            cover: coverPicture,
            openCover: openCover,
            bottomInset: bottomInset,
            loadImage: EditorPicture.loader(for: pictures, library: library, loadThumbnail: loadThumbnail),
            addImage: addPicture,
            copyImage: copyPicture,
            controller: controller,
            prepared: prepared,
            shown: shown
        )
    }
}

extension EditorNote {
    public init(
        pictures: [String: EditorPicture],
        cover: String? = nil,
        title: String,
        text: String,
        bottomInset: CGFloat = 120,
        library: Library? = nil,
        loadThumbnail: EditorThumbnailLoader? = nil
    ) {
        self.init(
            images: pictures.mapValues(\.image),
            cover: cover,
            title: title,
            text: text,
            bottomInset: bottomInset,
            loadImage: EditorPicture.loader(for: pictures, library: library, loadThumbnail: loadThumbnail)
        )
    }
}
