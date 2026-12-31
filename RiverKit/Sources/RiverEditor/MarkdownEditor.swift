import SwiftUI

public struct MarkdownEditor: View {
    let surface: EditorSurface

    public init(
        text: Binding<String>,
        title: Binding<String>,
        joinsTitle: Bool = false,
        isLoaded: Bool,
        areImagesLoaded: Bool,
        images: [String: EditorImage],
        cover: String? = nil,
        openCover: (() -> Void)? = nil,
        bottomInset: CGFloat = 120,
        loadImage: EditorImageLoader? = nil,
        addImage: @escaping EditorImageAdder,
        copyImage: EditorImageCopier? = nil,
        controller: Controller,
        prepared: PreparedEditor? = nil,
        shown: @escaping () -> Void
    ) {
        surface = EditorSurface(
            text: text,
            title: title,
            joinsTitle: joinsTitle,
            isLoaded: isLoaded,
            areImagesLoaded: areImagesLoaded,
            images: images,
            cover: cover,
            openCover: openCover,
            bottomInset: bottomInset,
            loadImage: loadImage,
            addImage: addImage,
            copyImage: copyImage,
            controller: controller,
            prepared: prepared,
            shown: shown
        )
    }

    public var body: some View {
        surface
    }

    public static func warmUp() {
        EditorPool.shared.prepareDeferred()
    }

    public static func releaseMemory() {
        EditorPool.shared.clear()
    }
}
